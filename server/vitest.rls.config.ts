import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    globals: true,
    environment: 'node',
    include: ['tests/rls.integration.test.ts', 'tests/chatTurns.integration.test.ts'],
    testTimeout: 30000,
    hookTimeout: 30000,
  },
});
