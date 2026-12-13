import { writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { stringify } from 'yaml';
import { openApiSpec } from '../src/config/openapi.js';

const outputPath = resolve(import.meta.dirname, '../../docs/openapi.yaml');
writeFileSync(outputPath, stringify(openApiSpec), 'utf8');
console.log(`Wrote OpenAPI 3.1 spec to ${outputPath}`);
