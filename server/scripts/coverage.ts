import { existsSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { loadEnv } from '../src/config/env.js';
import { IngestionService } from '../src/ingestion/pipeline.js';
import { createSupabaseClientFactory } from '../src/services/supabase.js';

interface ManifestDoc {
  id: string;
  title: string;
  product: string;
  version: string;
  docType: string;
  scenario: string;
}

async function run(): Promise<void> {
  const args = process.argv.slice(2);
  if (args.includes('--manifest')) {
    const manifestPath = resolve(import.meta.dirname, '../../eval/corpus_manifest.json');
    const manifest = JSON.parse(readFileSync(manifestPath, 'utf8')) as {
      documents: ManifestDoc[];
    };
    const byScenario = new Map<string, number>();
    const byProduct = new Map<string, number>();
    for (const d of manifest.documents) {
      byScenario.set(d.scenario, (byScenario.get(d.scenario) ?? 0) + 1);
      byProduct.set(d.product, (byProduct.get(d.product) ?? 0) + 1);
    }
    console.log(
      JSON.stringify(
        {
          mode: 'manifest-preview',
          totalPlannedDocuments: manifest.documents.length,
          byScenario: Object.fromEntries(byScenario),
          byProduct: Object.fromEntries(byProduct),
        },
        null,
        2
      )
    );
    return;
  }

  const localEnvPath = resolve(process.cwd(), '.env');
  if (existsSync(localEnvPath) && typeof process.loadEnvFile === 'function') {
    process.loadEnvFile(localEnvPath);
  }

  const env = loadEnv();
  const factory = createSupabaseClientFactory(env);
  const service = new IngestionService({
    env,
    adminClient: factory.createAdminClient(),
  });

  const report = await service.getCoverageReport();
  console.log(JSON.stringify(report, null, 2));
}

run().catch((err) => {
  console.error(err instanceof Error ? err.message : err);
  process.exitCode = 1;
});
