import type { SupabaseClient } from '@supabase/supabase-js';
import type { ConversationTurn } from '../rag/prompts.js';
import { featureNotEnabled } from '../utils/errors.js';

export interface ChatStreamInput {
  userId: string;
  userClient: SupabaseClient;
  question: string;
  conversationId: string;
  userMessageId: string;
  newConversation?: boolean;
  history?: readonly ConversationTurn[];
  productFilter?: string;
  versionFilter?: string;
  mode: 'rag' | 'llm_only';
  signal: AbortSignal;
  emitEvent: (event: string, payload: unknown) => void;
}

export interface ChatResponder {
  readonly isConfigured: boolean;
  streamAnswer(input: ChatStreamInput): Promise<void>;
  forgetRecentAnswer?(userId: string): void;
}

export class UnconfiguredChatResponder implements ChatResponder {
  public readonly isConfigured = false;

  public async streamAnswer(): Promise<void> {
    throw featureNotEnabled(
      'Grounded answer generation is scheduled for Phase 6 and is not configured yet.'
    );
  }
}
