export interface ChunkingOptions {
  targetTokens?: number;
  maxTokens?: number;
  overlapTokens?: number;
}

export interface DocumentChunk {
  position: number;
  headingPath: string;
  content: string;
  tokenCount: number;
}

interface StructuralBlock {
  kind: 'code' | 'table' | 'admonition' | 'text';
  text: string;
}

interface Section {
  headingPath: string;
  blocks: StructuralBlock[];
}

export function estimateTokens(text: string): number {
  const trimmed = text.trim();
  if (!trimmed) return 0;
  const wordCount = trimmed.split(/\s+/).length;
  const charEstimate = Math.ceil(trimmed.length / 4);
  return Math.max(1, Math.ceil((wordCount * 1.3 + charEstimate) / 2));
}

const ADMONITION_PREFIX_RE =
  /^(?:>\s*(?:\[![A-Z]+\]|(?:Warning|Caution|Important|Prerequisite|Prerequisites|Note)\s*:)|(?:\*\*|__)?(?:Warning|Caution|Important|Prerequisite|Prerequisites|Before you begin|Note)\s*(?:\*\*|__)?:)/i;

function isAdmonitionText(text: string): boolean {
  return ADMONITION_PREFIX_RE.test(text.trim());
}

function splitMarkdownSections(markdown: string): Section[] {
  const lines = markdown.replace(/\r\n/g, '\n').split('\n');
  const headingStack: Array<{ level: number; title: string }> = [];
  const sections: Section[] = [];

  let currentBlocks: StructuralBlock[] = [];
  let textBuffer: string[] = [];
  let currentHeadingPath = 'General';

  const flushTextBuffer = () => {
    const joined = textBuffer.join('\n').trim();
    textBuffer = [];
    if (!joined) return;
    // Split multiple blank-line-separated paragraphs while keeping blockquotes together
    const parts = joined
      .split(/\n{2,}/)
      .map((p) => p.trim())
      .filter(Boolean);
    for (const part of parts) {
      currentBlocks.push({
        kind: isAdmonitionText(part) ? 'admonition' : 'text',
        text: part,
      });
    }
  };

  const pushSection = () => {
    flushTextBuffer();
    if (currentBlocks.length > 0) {
      sections.push({
        headingPath: currentHeadingPath,
        blocks: currentBlocks,
      });
      currentBlocks = [];
    }
  };

  let i = 0;
  while (i < lines.length) {
    const line = lines[i]!;
    const trimmed = line.trim();

    // 1. Fenced code block (atomic)
    const fenceMatch = /^(```+|~~~+)/.exec(trimmed);
    if (fenceMatch) {
      flushTextBuffer();
      const fence = fenceMatch[1]!;
      const fenceChar = fence[0]!;
      const codeLines = [line];
      i += 1;
      while (i < lines.length) {
        const nextLine = lines[i]!;
        codeLines.push(nextLine);
        if (nextLine.trim().startsWith(fenceChar.repeat(fence.length))) {
          i += 1;
          break;
        }
        i += 1;
      }
      currentBlocks.push({
        kind: 'code',
        text: codeLines.join('\n').trim(),
      });
      continue;
    }

    // 2. Markdown heading
    const headingMatch = /^(#{1,6})\s+(.+)$/.exec(trimmed);
    if (headingMatch) {
      pushSection();
      const level = headingMatch[1]!.length;
      const title = headingMatch[2]!.trim();
      while (headingStack.length > 0 && headingStack[headingStack.length - 1]!.level >= level) {
        headingStack.pop();
      }
      headingStack.push({ level, title });
      currentHeadingPath = headingStack.map((h) => h.title).join(' > ');
      i += 1;
      continue;
    }

    // 3. Markdown table (lines starting with | and containing a separator row)
    if (
      trimmed.startsWith('|') &&
      i + 1 < lines.length &&
      /^\|\s*[-:]+/.test(lines[i + 1]!.trim())
    ) {
      flushTextBuffer();
      const tableLines = [line, lines[i + 1]!];
      i += 2;
      while (i < lines.length && lines[i]!.trim().startsWith('|')) {
        tableLines.push(lines[i]!);
        i += 1;
      }
      currentBlocks.push({
        kind: 'table',
        text: tableLines.join('\n').trim(),
      });
      continue;
    }

    textBuffer.push(line);
    i += 1;
  }

  pushSection();
  return sections;
}

function splitOversizedTable(tableText: string, maxTokens: number): string[] {
  const lines = tableText.split('\n');
  if (lines.length <= 3) return [tableText];
  const header = `${lines[0]}\n${lines[1]}`;
  const rows = lines.slice(2);
  const parts: string[] = [];
  let current = [header];

  for (const row of rows) {
    const candidate = [...current, row].join('\n');
    if (current.length > 1 && estimateTokens(candidate) > maxTokens) {
      parts.push(current.join('\n'));
      current = [header, row];
    } else {
      current.push(row);
    }
  }
  if (current.length > 1) {
    parts.push(current.join('\n'));
  }
  return parts;
}

function splitLongProse(text: string, maxTokens: number, overlapTokens: number): string[] {
  if (estimateTokens(text) <= maxTokens) {
    return [text];
  }
  const sentences = text.split(/(?<=[.!?])\s+(?=[A-Z0-9`])/);
  if (sentences.length <= 1) {
    // Hard word-boundary fallback for unbroken lines
    const words = text.split(/\s+/);
    const step = Math.max(20, Math.floor(maxTokens * 0.7));
    const overlapWords = Math.min(Math.floor(overlapTokens * 0.7), Math.floor(step / 3));
    const out: string[] = [];
    let start = 0;
    while (start < words.length) {
      const end = Math.min(words.length, start + step);
      out.push(words.slice(start, end).join(' '));
      if (end >= words.length) break;
      start = Math.max(start + 1, end - overlapWords);
    }
    return out;
  }

  const chunks: string[] = [];
  let current: string[] = [];
  for (const sentence of sentences) {
    const candidate = [...current, sentence].join(' ');
    if (current.length > 0 && estimateTokens(candidate) > maxTokens) {
      chunks.push(current.join(' '));
      // Retain trailing overlap sentences
      const overlap: string[] = [];
      for (let j = current.length - 1; j >= 0; j -= 1) {
        const s = current[j]!;
        if (estimateTokens([s, ...overlap].join(' ')) <= overlapTokens) {
          overlap.unshift(s);
        } else {
          break;
        }
      }
      current = [...overlap, sentence];
    } else {
      current.push(sentence);
    }
  }
  if (current.length > 0) {
    chunks.push(current.join(' '));
  }
  return chunks;
}

function groupAtomicUnits(blocks: StructuralBlock[], maxTokens: number): string[] {
  const expanded: StructuralBlock[] = [];
  for (const block of blocks) {
    if (block.kind === 'table' && estimateTokens(block.text) > maxTokens) {
      for (const tablePart of splitOversizedTable(block.text, maxTokens)) {
        expanded.push({ kind: 'table', text: tablePart });
      }
    } else if (block.kind === 'text' && estimateTokens(block.text) > maxTokens) {
      for (const prosePart of splitLongProse(block.text, maxTokens, 40)) {
        expanded.push({ kind: 'text', text: prosePart });
      }
    } else {
      expanded.push(block);
    }
  }

  // Never separate a warning / prerequisite admonition from the command or step block that follows it.
  const atomicUnits: string[] = [];
  let i = 0;
  while (i < expanded.length) {
    const curr = expanded[i]!;
    if (curr.kind === 'admonition' && i + 1 < expanded.length) {
      const combinedParts = [curr.text];
      let j = i + 1;
      // Bond consecutive warning/prerequisite lines and the immediate following code/step block
      while (j < expanded.length && expanded[j]!.kind === 'admonition') {
        combinedParts.push(expanded[j]!.text);
        j += 1;
      }
      if (j < expanded.length) {
        combinedParts.push(expanded[j]!.text);
        j += 1;
      }
      atomicUnits.push(combinedParts.join('\n\n'));
      i = j;
      continue;
    }

    atomicUnits.push(curr.text);
    i += 1;
  }

  return atomicUnits;
}

export function chunkMarkdown(markdown: string, options: ChunkingOptions = {}): DocumentChunk[] {
  const targetTokens = Math.max(80, options.targetTokens ?? 450);
  const maxTokens = Math.max(targetTokens, options.maxTokens ?? 600);
  const overlapTokens = Math.max(
    0,
    Math.min(options.overlapTokens ?? 60, Math.floor(targetTokens / 2))
  );

  const sections = splitMarkdownSections(markdown);
  const results: DocumentChunk[] = [];
  let position = 0;

  for (const section of sections) {
    const units = groupAtomicUnits(section.blocks, maxTokens);
    let currentUnits: string[] = [];

    const flushChunk = () => {
      if (currentUnits.length === 0) return;
      const body = currentUnits.join('\n\n').trim();
      if (!body) return;
      const contentWithHeading =
        section.headingPath && section.headingPath !== 'General'
          ? `### ${section.headingPath}\n\n${body}`
          : body;
      results.push({
        position,
        headingPath: section.headingPath,
        content: contentWithHeading,
        tokenCount: estimateTokens(contentWithHeading),
      });
      position += 1;
    };

    for (const unit of units) {
      const candidateBody = [...currentUnits, unit].join('\n\n');
      const candidateTokens = estimateTokens(candidateBody);

      if (currentUnits.length > 0 && candidateTokens > targetTokens) {
        // Allow slightly over target up to maxTokens when keeping cohesive units
        if (candidateTokens <= maxTokens && currentUnits.length === 1) {
          currentUnits.push(unit);
          continue;
        }
        flushChunk();

        // Carry non-code trailing overlap from previous chunk if it fits overlapTokens
        const overlapSeed: string[] = [];
        if (overlapTokens > 0) {
          for (let k = currentUnits.length - 1; k >= 0; k -= 1) {
            const tail = currentUnits[k]!;
            if (/```|~~~/.test(tail)) break;
            if (estimateTokens([tail, ...overlapSeed].join('\n\n')) <= overlapTokens) {
              overlapSeed.unshift(tail);
            } else {
              break;
            }
          }
        }
        currentUnits = [...overlapSeed, unit];
      } else {
        currentUnits.push(unit);
      }
    }

    flushChunk();
  }

  return results;
}
