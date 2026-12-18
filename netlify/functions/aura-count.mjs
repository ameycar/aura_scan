const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type, X-Aura-App-Token',
  'Content-Type': 'application/json; charset=utf-8',
};

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: CORS_HEADERS,
  });
}

function buildPrompt({ targetDescription, sampleX, sampleY }) {
  const clean = (targetDescription || '').trim();
  const hasSample = typeof sampleX === 'number' && typeof sampleY === 'number';

  if (hasSample) {
    const sy = Math.min(1000, Math.max(0, Math.round(sampleY * 1000)));
    const sx = Math.min(1000, Math.max(0, Math.round(sampleX * 1000)));
    const materialHint = clean
      ? `El usuario indicó que este objeto es: "${clean}". Usa ese nombre en "detectedLabel" y busca SOLO unidades iguales a "${clean}".`
      : 'Identifica el objeto físico exacto bajo la mira magenta.';

    return `Eres un sistema industrial de auditoría de inventario y detección de objetos.
En la imagen hay una mira circular magenta delgada sobre UN objeto de referencia en [y=${sy}, x=${sx}] (escala 0..1000).
${materialHint}

REGLAS ESTRICTAS:
1. Localiza TODAS las unidades físicas reales de ese MISMO objeto visibles en la imagen (incluyendo la marcada Y todas sus vecinas aunque estén pegadas, inclinadas, en mano o parcialmente tapadas).
2. CRÍTICO: Si hay varias unidades iguales visibles (o si mencionas un número en "notes"), "detections" DEBE contener una caja box_2d separada para CADA UNA. Nunca devuelvas solo 1 caja si hay más de 1 unidad.
3. Cada box_2d: [ymin, xmin, ymax, xmax] (enteros 0..1000) debe estar centrado con precisión exacta sobre la cara/boquilla/cuerpo visible real de esa pieza en la imagen completa, NUNCA en una fila artificial.
4. IGNORA fondos, calculadoras, POS, teclas, manos, mesas, sombras, reflejos u otros objetos distintos.
5. Nunca dupliques una misma pieza.
6. Responde SOLO JSON válido:
{"detectedLabel":"nombre corto en español","confidence":"alta|media|baja","notes":"máximo 1 frase breve","detections":[{"box_2d":[ymin,xmin,ymax,xmax]}]}`;
  }

  if (clean.length > 0) {
    return `Eres un sistema industrial de auditoría de inventario y detección de objetos.
El usuario quiere contar exclusivamente: "${clean}".

REGLAS ESTRICTAS:
1. Detecta TODAS las unidades físicas reales de "${clean}" visibles en la imagen (incluyendo piezas pegadas, inclinadas o parcialmente tapadas).
2. Devuelve una caja ajustada box_2d: [ymin, xmin, ymax, xmax] (enteros 0..1000) centrada con precisión exacta sobre cada unidad real.
3. CRÍTICO: La cantidad de elementos en "detections" debe coincidir exactamente con el número real de unidades que describas en "notes".
4. IGNORA fondos, calculadoras, POS, teclas, reflejos, sombras, manos u objetos diferentes.
5. Si no ves ninguno, devuelve "detections": []. Nunca inventes unidades.
6. Responde SOLO JSON válido:
{"detectedLabel":"nombre corto en español","confidence":"alta|media|baja","notes":"máximo 1 frase breve","detections":[{"box_2d":[ymin,xmin,ymax,xmax]}]}`;
  }

  return `Eres un sistema industrial de auditoría de inventario y detección de objetos.
Identifica el grupo principal de objetos físicos contables en primer plano (ej: burbujeros, caramelos, cubos, frascos, cajas, tablas, tubos, lapiceros).

REGLAS ESTRICTAS:
1. Cuenta ÚNICAMENTE las unidades físicas reales de ese objeto principal en primer plano.
2. Devuelve una caja ajustada box_2d: [ymin, xmin, ymax, xmax] (enteros 0..1000) centrada exactamente sobre cada unidad individual.
3. La cantidad en "detections" debe coincidir exactamente con las unidades que describas en "notes".
4. IGNORA calculadoras, lectores POS, teclas, celulares, mesas, reflejos, sombras, paredes o ruido del fondo.
5. Responde SOLO JSON válido:
{"detectedLabel":"nombre corto en español","confidence":"alta|media|baja","notes":"máximo 1 frase breve","detections":[{"box_2d":[ymin,xmin,ymax,xmax]}]}`;
}

function extractJsonText(text) {
  let clean = (text || '').trim();
  if (clean.startsWith('```')) {
    clean = clean
      .replace(/^```(?:json)?\s*/i, '')
      .replace(/\s*```$/i, '')
      .trim();
  }
  const firstBrace = clean.indexOf('{');
  const lastBrace = clean.lastIndexOf('}');
  if (firstBrace !== -1 && lastBrace > firstBrace) {
    return clean.slice(firstBrace, lastBrace + 1);
  }
  return clean;
}

function normalizeDetections(parsed) {
  const rawDetections = Array.isArray(parsed?.detections)
    ? parsed.detections
    : [];
  const rawPoints = Array.isArray(parsed?.points) ? parsed.points : [];
  const detections = [];

  for (const item of rawDetections) {
    const box = item?.box_2d;
    if (!Array.isArray(box) || box.length !== 4) continue;
    const vals = box.map((v) => Number(v));
    if (vals.some((v) => Number.isNaN(v))) continue;
    const ymin = Math.min(vals[0], vals[2]);
    const ymax = Math.max(vals[0], vals[2]);
    const xmin = Math.min(vals[1], vals[3]);
    const xmax = Math.max(vals[1], vals[3]);
    detections.push({ box_2d: [ymin, xmin, ymax, xmax] });
  }

  if (detections.length === 0 && rawPoints.length > 0) {
    for (const pt of rawPoints) {
      const y = Number(pt?.y);
      const x = Number(pt?.x);
      if (Number.isNaN(y) || Number.isNaN(x)) continue;
      const delta = x <= 1 && y <= 1 ? 0.025 : 25;
      detections.push({
        box_2d: [y - delta, x - delta, y + delta, x + delta],
      });
    }
  }

  return {
    detectedLabel: String(parsed?.detectedLabel || '').trim(),
    confidence: ['alta', 'media', 'baja'].includes(parsed?.confidence)
      ? parsed.confidence
      : 'media',
    notes: String(parsed?.notes || '').trim(),
    detections,
  };
}

async function fetchWithTimeout(url, options, timeoutMs) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    return await fetch(url, { ...options, signal: controller.signal });
  } finally {
    clearTimeout(timer);
  }
}

async function callGemini({ apiKey, models, prompt, imageBase64, timeoutMs }) {
  const errors = [];

  for (const model of models) {
    const generationConfig = {
      temperature: 0.1,
      maxOutputTokens: 1500,
      responseMimeType: 'application/json',
      responseSchema: {
        type: 'OBJECT',
        properties: {
          detectedLabel: { type: 'STRING' },
          confidence: { type: 'STRING', enum: ['alta', 'media', 'baja'] },
          notes: { type: 'STRING' },
          detections: {
            type: 'ARRAY',
            items: {
              type: 'OBJECT',
              properties: {
                box_2d: {
                  type: 'ARRAY',
                  items: { type: 'INTEGER' },
                },
              },
              required: ['box_2d'],
            },
          },
        },
        required: ['detectedLabel', 'confidence', 'detections'],
      },
    };

    if (model.startsWith('gemini-2.5-flash')) {
      generationConfig.thinkingConfig = { thinkingBudget: 0 };
    }

    const payload = {
      contents: [
        {
          parts: [
            { text: prompt },
            {
              inline_data: {
                mime_type: 'image/jpeg',
                data: imageBase64,
              },
            },
          ],
        },
      ],
      generationConfig,
    };

    const url = `[https://generativelanguage.googleapis.com/v1beta/models/$](https://generativelanguage.googleapis.com/v1beta/models/$){encodeURIComponent(
      model,
    )}:generateContent`;

    try {
      const resp = await fetchWithTimeout(
        url,
        {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'x-goog-api-key': apiKey,
          },
          body: JSON.stringify(payload),
        },
        timeoutMs,
      );

      if (!resp.ok) {
        const errText = await resp.text();
        let detail = `HTTP ${resp.status}`;
        try {
          const parsedErr = JSON.parse(errText);
          if (parsedErr?.error?.message) {
            detail = `HTTP ${resp.status}: ${parsedErr.error.message}`;
          }
        } catch (_) {}
        errors.push(`gemini/${model}: ${detail}`);
        if (resp.status === 400 || resp.status === 401 || resp.status === 403) {
          break;
        }
        continue;
      }

      const data = await resp.json();
      const rawText = data?.candidates?.[0]?.content?.parts?.[0]?.text;
      if (!rawText) {
        errors.push(`gemini/${model}: respuesta vacía`);
        continue;
      }
      const parsed = JSON.parse(extractJsonText(rawText));
      return {
        ...normalizeDetections(parsed),
        engineUsed: `Gemini (${model})`,
      };
    } catch (err) {
      const isTimeout = err?.name === 'AbortError';
      const msg = isTimeout ? `timeout (${timeoutMs}ms)` : String(err);
      errors.push(`gemini/${model}: ${msg}`);
      if (isTimeout) break;
    }
  }

  throw new Error(errors.join(' | '));
}

async function callOpenAICompatible({
  endpoint,
  apiKey,
  models,
  providerLabel,
  extraHeaders = {},
  prompt,
  imageBase64,
  timeoutMs,
}) {
  const errors = [];

  for (const model of models) {
    const payload = {
      model,
      temperature: 0.1,
      max_tokens: 1500,
      response_format: { type: 'json_object' },
      messages: [
        {
          role: 'user',
          content: [
            { type: 'text', text: prompt },
            {
              type: 'image_url',
              image_url: {
                url: `data:image/jpeg;base64,${imageBase64}`,
                detail: 'high',
              },
            },
          ],
        },
      ],
    };

    try {
      const resp = await fetchWithTimeout(
        endpoint,
        {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            Authorization: `Bearer ${apiKey}`,
            ...extraHeaders,
          },
          body: JSON.stringify(payload),
        },
        timeoutMs,
      );

      if (!resp.ok) {
        const errText = await resp.text();
        let detail = `HTTP ${resp.status}`;
        try {
          const parsedErr = JSON.parse(errText);
          if (parsedErr?.error?.message) {
            detail = `HTTP ${resp.status}: ${parsedErr.error.message}`;
          }
        } catch (_) {}
        errors.push(`${providerLabel}/${model}: ${detail}`);
        continue;
      }

      const data = await resp.json();
      const rawText = data?.choices?.[0]?.message?.content;
      if (!rawText) {
        errors.push(`${providerLabel}/${model}: respuesta vacía`);
        continue;
      }

      const parsed = JSON.parse(extractJsonText(rawText));
      return {
        ...normalizeDetections(parsed),
        engineUsed: `${providerLabel} (${model})`,
      };
    } catch (err) {
      const msg =
        err?.name === 'AbortError' ? `timeout (${timeoutMs}ms)` : String(err);
      errors.push(`${providerLabel}/${model}: ${msg}`);
    }
  }

  throw new Error(errors.join(' | '));
}

export default async (req) => {
  const startMs = Date.now();
  if (req.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  }
  if (req.method !== 'POST') {
    return jsonResponse({ ok: false, error: 'Método no permitido' }, 405);
  }

  const requiredToken = (process.env.AURA_APP_TOKEN || '').trim();
  if (requiredToken) {
    const incomingToken = (req.headers.get('x-aura-app-token') || '').trim();
    if (incomingToken !== requiredToken) {
      return jsonResponse(
        { ok: false, error: 'Token de aplicación inválido.' },
        401,
      );
    }
  }

  let body;
  try {
    body = await req.json();
  } catch (_) {
    return jsonResponse({ ok: false, error: 'JSON inválido.' }, 400);
  }

  const imageBase64 = String(body?.imageBase64 || '').trim();
  if (!imageBase64 || imageBase64.length > 4_500_000) {
    return jsonResponse(
      { ok: false, error: 'Imagen vacía o excede el límite permitido.' },
      400,
    );
  }

  const targetDescription = String(body?.targetDescription || '').trim();
  const sampleX = typeof body?.sampleX === 'number' ? body.sampleX : undefined;
  const sampleY = typeof body?.sampleY === 'number' ? body.sampleY : undefined;
  const preferredModel = String(body?.preferredModel || '').trim();

  const prompt = buildPrompt({ targetDescription, sampleX, sampleY });

  const geminiKey = (process.env.GEMINI_API_KEY || '').trim();
  const openRouterKey = (process.env.OPENROUTER_API_KEY || '').trim();
  const openAiKey = (process.env.OPENAI_API_KEY || '').trim();

  const primaryTimeoutMs = Number(process.env.PRIMARY_TIMEOUT_MS || 8500);
  const fallbackTimeoutMs = Number(process.env.FALLBACK_TIMEOUT_MS || 9000);

  if (!geminiKey && !openRouterKey && !openAiKey) {
    return jsonResponse(
      {
        ok: false,
        error:
          'Servidor sin claves configuradas. Agrega GEMINI_API_KEY y/o OPENROUTER_API_KEY en Netlify.',
      },
      500,
    );
  }

  const trace = [];

  if (geminiKey) {
    const envModels = (
      process.env.GEMINI_MODELS || 'gemini-3.8-flash,gemini-2.5-flash'
    )
      .split(',')
      .map((m) => m.trim())
      .filter(Boolean);
    const modelList = Array.from(
      new Set([
        ...(preferredModel && preferredModel.startsWith('gemini-')
          ? [preferredModel]
          : []),
        ...envModels,
      ]),
    ).slice(0, 2);

    try {
      const result = await callGemini({
        apiKey: geminiKey,
        models: modelList,
        prompt,
        imageBase64,
        timeoutMs: primaryTimeoutMs,
      });
      return jsonResponse(
        { ok: true, elapsedMs: Date.now() - startMs, ...result },
        200,
      );
    } catch (err) {
      trace.push(err.message);
    }
  }

  if (openRouterKey) {
    const orModels = (
      process.env.OPENROUTER_MODELS ||
      'openai/gpt-4.1-mini,qwen/qwen2.5-vl-72b-instruct'
    )
      .split(',')
      .map((m) => m.trim())
      .filter(Boolean)
      .slice(0, 2);

    try {
      const result = await callOpenAICompatible({
        endpoint: '[https://openrouter.ai/api/v1/chat/completions](https://openrouter.ai/api/v1/chat/completions)',
        apiKey: openRouterKey,
        models: orModels,
        providerLabel: 'OpenRouter',
        extraHeaders: {
          'HTTP-Referer': '[https://aurascanoficial.netlify.app](https://aurascanoficial.netlify.app)',
          'X-Title': 'AURA COUNT',
        },
        prompt,
        imageBase64,
        timeoutMs: fallbackTimeoutMs,
      });
      return jsonResponse(
        { ok: true, elapsedMs: Date.now() - startMs, ...result },
        200,
      );
    } catch (err) {
      trace.push(err.message);
    }
  }

  if (openAiKey) {
    const oaiModels = (process.env.OPENAI_MODELS || 'gpt-4.1-mini')
      .split(',')
      .map((m) => m.trim())
      .filter(Boolean)
      .slice(0, 1);

    try {
      const result = await callOpenAICompatible({
        endpoint: '[https://api.openai.com/v1/chat/completions](https://api.openai.com/v1/chat/completions)',
        apiKey: openAiKey,
        models: oaiModels,
        providerLabel: 'OpenAI',
        prompt,
        imageBase64,
        timeoutMs: fallbackTimeoutMs,
      });
      return jsonResponse(
        { ok: true, elapsedMs: Date.now() - startMs, ...result },
        200,
      );
    } catch (err) {
      trace.push(err.message);
    }
  }

  return jsonResponse(
    {
      ok: false,
      elapsedMs: Date.now() - startMs,
      error: `Todos los motores fallaron temporalmente. Detalle: ${trace.join(
        ' || ',
      )}`,
    },
    502,
  );
};
