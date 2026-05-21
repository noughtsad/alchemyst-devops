import { Logger, registerWorker } from 'iii-sdk';

const iii = registerWorker(process.env.III_URL ?? 'ws://localhost:49134');
const logger = new Logger();

function toErrorMessage(error: unknown): string {
  if (error instanceof Error) {
    return error.message;
  }

  if (typeof error === 'string') {
    return error;
  }

  try {
    return JSON.stringify(error);
  } catch {
    return String(error);
  }
}

async function normalizeHttpBody(payload: {
  body?: unknown;
  request_body?: { readAll: () => Promise<Buffer> };
}): Promise<Record<string, any>> {
  let rawBody = payload.body;

  if (
    (rawBody === null || rawBody === undefined) &&
    payload.request_body &&
    typeof payload.request_body.readAll === 'function'
  ) {
    const bodyBuffer = await payload.request_body.readAll();
    rawBody = bodyBuffer.length > 0 ? bodyBuffer.toString('utf-8') : '{}';
  }

  const parsedBody =
    typeof rawBody === 'string'
      ? (JSON.parse(rawBody) as Record<string, any>)
      : rawBody;

  if (!parsedBody || typeof parsedBody !== 'object' || Array.isArray(parsedBody)) {
    throw new Error('Request body must be a JSON object.');
  }

  if (!Array.isArray((parsedBody as { messages?: unknown }).messages)) {
    throw new Error('Request body must include a messages array.');
  }

  return parsedBody as Record<string, any>;
}

iii.registerFunction(
  'inference::get_response',
  async (payload: { messages: Record<string, any> } & Record<string, any>) => {
    logger.info('inference::get_response called in TypeScript', payload);

    try {
      const result = await iii.trigger({
        function_id: 'inference::run_inference',
        payload,
        timeoutMs: 120000,
      });

      return {
        response: result,
        success:
          "You've connected two workers and they're interoperating seamlessly, now let's add a few more workers to expand this project's functionality.",
      };
    } catch (error) {
      const errorMessage = toErrorMessage(error);
      logger.error(`inference::run_inference failed: ${errorMessage}`);
      throw new Error(`Inference worker failed: ${errorMessage}`);
    }
  },
);

// --- Uncomment after: iii worker add iii-http ---
iii.registerFunction(
  'http::run_inference_over_http',
  async (payload: { body?: unknown; request_body?: { readAll: () => Promise<Buffer> } }) => {
    try {
      const requestBody = await normalizeHttpBody(payload);
      const result = await iii.trigger({
        function_id: 'inference::get_response',
        payload: requestBody,
        timeoutMs: 120000,
      });

      logger.info('Running http inference...');
      return {
        status_code: 200,
        body: { result },
        headers: { 'Content-Type': 'application/json' },
      };
    } catch (error) {
      const errorMessage = toErrorMessage(error);
      logger.error(`http::run_inference_over_http failed: ${errorMessage}`);

      return {
        status_code: 400,
        body: { error: errorMessage },
        headers: { 'Content-Type': 'application/json' },
      };
    }
  },
);

iii.registerTrigger({
  type: 'http',
  function_id: 'http::run_inference_over_http',
  config: { api_path: '/v1/chat/completions', http_method: 'POST' },
});

logger.info('Caller worker started - listening for calls');
