import { createApp } from './app.js';
import { loadEnv } from './config/env.js';
import { createLogger } from './utils/logger.js';

const env = loadEnv();
const logger = createLogger();
const app = createApp({ env, logger });

const server = app.listen(env.PORT, '0.0.0.0', (err?: Error) => {
  if (err) {
    logger.error({ err, port: env.PORT }, 'Failed to bind HTTP server');
    process.exit(1);
  }
  logger.info({ port: env.PORT, nodeEnv: env.NODE_ENV }, 'InfraAssist API listening');
});

server.on('error', (err) => {
  logger.error({ err, port: env.PORT }, 'HTTP server error');
  process.exit(1);
});

let shuttingDown = false;

function gracefulShutdown(signal: string): void {
  if (shuttingDown) {
    return;
  }
  shuttingDown = true;
  logger.info({ signal }, 'shutdown signal received, closing HTTP server');

  const forceExitTimer = setTimeout(() => {
    logger.error('graceful shutdown timed out, forcing exit');
    process.exit(1);
  }, 10_000);
  forceExitTimer.unref();

  server.close((err) => {
    clearTimeout(forceExitTimer);
    if (err) {
      logger.error({ err }, 'error while closing HTTP server');
      process.exit(1);
    }
    logger.info('HTTP server closed cleanly');
    process.exit(0);
  });
}

process.on('SIGTERM', () => gracefulShutdown('SIGTERM'));
process.on('SIGINT', () => gracefulShutdown('SIGINT'));
