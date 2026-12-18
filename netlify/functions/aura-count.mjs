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

function buildFastPointPrompt({ targetDescription, sampleX, sampleY, hasSamplePatch, massive }) {
  const clean = (targetDescription || '').trim();
  const hasPoint = typeof sampleX === 'number' && typeof sampleY === 'number';
  const densityNote = massive
    ? 'Esta imagen puede ser un cuadrante de una pila densa. Marca CADA unidad visible aunque esté muy junta o en el borde.'
    : 'Marca únicamente las unidades físicas reales visibles en primer plano.';

  let targetRule = 'Identifica el grupo principal de objetos físicos contables en primer plano.';
  if (hasSamplePatch && clean) {
    targetRule = `La IMAGEN 2 es una muestra ampliada del objeto a contar ("${clean}"). En la IMAGEN 1 marca TODAS las unidades físicas iguales a "${clean}" y a la muestra.`;
  } else if (hasSamplePatch) {
    targetRule = 'La IMAGEN 2 es una muestra ampliada del objeto de referencia. En la IMAGEN 1 marca TODAS las unidades físicas de ese MISMO tipo de objeto.';
  } else if (hasPoint && clean) {
    const sy = Math.min(1000, Math.max(0, Math.round(sampleY * 1000)));
    const sx = Math.min(1000, Math.max(0, Math.round(sampleX * 1000)));
    targetRule = `El usuario tocó el objeto "${clean}" en [y=${sy}, x=${sx}] (escala 0..1000). Marca TODAS las unidades iguales a "${clean}" visibles en la imagen (incluyendo la tocada y sus vecinas).`;
  } else if (hasPoint) {
    const sy = Math.min(1000, Math.max(0, Math.round(sampleY * 1000)));
    const sx = Math.min(1000, Math.max(0, Math.round(sampleX * 1000)));
    targetRule = `Hay un punto de referencia sobre UN objeto en [y=${sy}, x=${sx}] (escala 0..1000). Identifica ese objeto y marca TODAS las unidades iguales visibles (incluyendo la tocada).`;
  } else if (clean) {
    targetRule = `Cuenta exclusivamente todas las unidades físicas reales de "${clean}".`;
  }

  return `Sistema de conteo visual de alta velocidad y precisión.
${targetRule}
${densityNote}

REGLAS:
1. Devuelve UN punto central [y, x] (enteros 0..1000) sobre el centro visible de CADA unidad en la IMAGEN 1.
2. Nunca dupliques una unidad ni pongas puntos en fila artificial. Si no hay unidades, devuelve "pts": [].
3. Ignora fondos, manos, mesas, sombras, reflejos, teclas y objetos de otro tipo.
4. Responde SOLO JSON compacto:
{"label":"nombre corto","conf":"alta|media|baja","pts":[[y,x]]}`;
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

function normalizePointsOutput(parsed) {
  const pts = [];
  const rawPts = Array.isArray(parsed?.pts)
    ? parsed.pts
    : (Array.isArray(parsed?.points) ? parsed.points : []);

  for (const item of rawPts) {
    if (Array.isArray(item) && item.length >= 2) {
      const y = Number(item[0]);
      const x = Number(item[1]);
      if (!Number.isNaN(y) && !Number.isNaN(x)) {
        pts.push([Math.round(y), Math.round(x)]);
      }
    } else if (item && typeof item === 'object') {
      const y = Number(item.y);
      const x = Number(item.x);
      if (!Number.isNaN(y) && !Number.isNaN(x)) {
        pts.push([Math.round(y), Math.round(x)]);
      }
    }
  }

  if (pts.length === 0 && Array.isArray(parsed?.detections)) {
    for (const det of parsed.detections) {
      const b = det?.box_2d;
      if (Array.isArray(b) && b.length === 4) {
        const vals = b.map(Number);
        if (!vals.some(Number.isNaN)) {
          pts.push([
            Math.round((vals[0] + vals[2]) * 0.5),
            Math.round((vals[1] + vals[3]) * 0.5),
          ]);
        }
      }
    }
  }

  const label = String(parsed?.label || parsed?.detectedLabel || '').trim();
  const rawConf = String(parsed?.conf || parsed?.confidence || 'media').trim().toLowerCase();
  const confidence = ['alta', 'media', 'baja'].includes(rawConf) ? rawConf : 'media';

  return {
    detectedLabel: label,
    confidence,
    notes: String(parsed?.notes || '').trim(),
    pts,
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

async function callFalMassive({ falKey, imageBase64, targetDescription, timeoutMs }) {
  const endpoint = 'https://fal.run/fal-ai/florence-2-large/open-vocabulary-detection';
  const resp = await fetchWithTimeout(
    endpoint,
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Key ${falKey}`,
      },
      body: JSON.stringify({
        image_url: `data:image/jpeg;base64,${imageBase64}`,
        text_input: targetDescription,
      }),
    },
    timeoutMs,
  );

  if (!resp.ok) {
    throw new Error(`Fal/florence-2: HTTP ${resp.status}`);
  }

  const data = await resp.json();
  const bboxes = data?.results?.bboxes || [];
  const imgW = Number(data?.image?.width || 0);
  const imgH = Number(data?.image?.height || 0);
  const pts = [];

  for (const box of bboxes) {
    const x = Number(box?.x);
    const y = Number(box?.y);
    const w = Number(box?.w);
    const h = Number(box?.h);
    if ([x, y, w, h].some(Number.isNaN)) continue;
    const cx = x + w * 0.5;
    const cy = y + h * 0.5;
    if (imgW > 0 && imgH > 0) {
      pts.push([Math.round((cy / imgH) * 1000), Math.round((cx / imgW) * 1000)]);
    } else if (cx <= 1 && cy <= 1) {
      pts.push([Math.round(cy * 1000), Math.round(cx * 1000)]);
    }
  }

  if (pts.length === 0) {
    throw new Error('Fal/florence-2: 0 detecciones');
  }

  return {
    detectedLabel: targetDescription,
    confidence: 'alta',
    notes: 'Detector masivo GPU (Florence-2)',
    pts,
    engineUsed: 'Fal GPU (Florence-2)',
  };
}

async function callGemini({ apiKey, models, prompt, imageBase64, samplePatchBase64, timeoutMs }) {
  const errors = [];

  for (const model of models) {
    const parts = [
      { text: prompt },
      { inline_data: { mime_type: 'image/jpeg', data: imageBase64 } },
    ];
    if (samplePatchBase64) {
      parts.push({ inline_data: { mime_type: 'image/jpeg', data: samplePatchBase64 } });
    }

    const baseGenConfig = {
      temperature: 0.05,
      maxOutputTokens: 1200,
      responseMimeType: 'application/json',
      responseSchema: {
        type: 'OBJECT',
        properties: {
          label: { type: 'STRING' },
          conf: { type: 'STRING', enum: ['alta', 'media', 'baja'] },
          pts: {
            type: 'ARRAY',
            items: {
              type: 'ARRAY',
              items: { type: 'INTEGER' },
            },
          },
        },
        required: ['label', 'conf', 'pts'],
      },
    };

    const url = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent`;

    // Intenta primero con thinkingBudget: 0 para máxima velocidad; si el modelo no lo admite (400), reintenta sin él
    for (const tryNoThinking of [true, false]) {
      const generationConfig = { ...baseGenConfig };
      if (tryNoThinking) {
        generationConfig.thinkingConfig = { thinkingBudget: 0 };
      }

      try {
        const resp = await fetchWithTimeout(
          url,
          {
            method: 'POST',
            headers: {
              'Content-Type': 'application/json',
              'x-goog-api-key': apiKey,
            },
            body: JSON.stringify({ contents: [{ parts }], generationConfig }),
          },
          timeoutMs,
        );

        if (!resp.ok) {
          const errText = await resp.text();
          if (resp.status === 400 && tryNoThinking && /thinking/i.test(errText)) {
            continue;
          }
          let detail = `HTTP ${resp.status}`;
          try {
            const parsedErr = JSON.parse(errText);
            if (parsedErr?.error?.message) {
              detail = `HTTP ${resp.status}: ${parsedErr.error.message}`;
            }
          } catch (_) {}
          errors.push(`gemini/${model}: ${detail}`);
          break;
        }

        const data = await resp.json();
        const rawText = data?.candidates?.[0]?.content?.parts?.[0]?.text;
        if (!rawText) {
          errors.push(`gemini/${model}: respuesta vacía`);
          break;
        }
        const parsed = JSON.parse(extractJsonText(rawText));
        return {
          ...normalizePointsOutput(parsed),
          engineUsed: `Gemini (${model})`,
        };
      } catch (err) {
        const isTimeout = err?.name === 'AbortError';
        errors.push(`gemini/${model}: ${isTimeout ? `timeout (${timeoutMs}ms)` : String(err)}`);
        if (isTimeout) {
          throw new Error(errors.join(' | '));
        }
        break;
      }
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
  samplePatchBase64,
  massive,
  timeoutMs,
}) {
  const errors = [];

  for (const model of models) {
    const content = [
      { type: 'text', text: prompt },
      {
        type: 'image_url',
        image_url: {
          url: `data:image/jpeg;base64,${imageBase64}`,
          detail: massive ? 'high' : 'auto',
        },
      },
    ];
    if (samplePatchBase64) {
      content.push({
        type: 'image_url',
        image_url: {
          url: `data:image/jpeg;base64,${samplePatchBase64}`,
          detail: 'low',
        },
      });
    }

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
          body: JSON.stringify({
            model,
            temperature: 0.05,
            max_tokens: 1200,
            response_format: { type: 'json_object' },
            messages: [{ role: 'user', content }],
          }),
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
        ...normalizePointsOutput(parsed),
        engineUsed: `${providerLabel} (${model})`,
      };
    } catch (err) {
      const msg = err?.name === 'AbortError' ? `timeout (${timeoutMs}ms)` : String(err);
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
      return jsonResponse({ ok: false, error: 'Token de aplicación inválido.' }, 401);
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
    return jsonResponse({ ok: false, error: 'Imagen vacía o excede el límite permitido.' }, 400);
  }

  const samplePatchBase64 = String(body?.samplePatchBase64 || '').trim();
  const targetDescription = String(body?.targetDescription || '').trim();
  const sampleX = typeof body?.sampleX === 'number' ? body.sampleX : undefined;
  const sampleY = typeof body?.sampleY === 'number' ? body.sampleY : undefined;
  const preferredModel = String(body?.preferredModel || '').trim();
  const massive = body?.mode === 'massive';

  const geminiKey = (process.env.GEMINI_API_KEY || '').trim();
  const openRouterKey = (process.env.OPENROUTER_API_KEY || '').trim();
  const openAiKey = (process.env.OPENAI_API_KEY || '').trim();
  const falKey = (process.env.FAL_KEY || '').trim();

  const primaryTimeoutMs = Number(process.env.PRIMARY_TIMEOUT_MS || 7000);
  const fallbackTimeoutMs = Number(process.env.FALLBACK_TIMEOUT_MS || 8500);

  if (!geminiKey && !openRouterKey && !openAiKey && !falKey) {
    return jsonResponse(
      { ok: false, error: 'Servidor sin claves configuradas en Netlify.' },
      500,
    );
  }

  const trace = [];

  // 0. Detector GPU Masivo opcional (si agregas FAL_KEY en Netlify)
  if (massive && falKey && targetDescription) {
    try {
      const falRes = await callFalMassive({
        falKey,
        imageBase64,
        targetDescription,
        timeoutMs: 7500,
      });
      return jsonResponse({ ok: true, elapsedMs: Date.now() - startMs, ...falRes }, 200);
    } catch (err) {
      trace.push(err.message);
    }
  }

  const prompt = buildFastPointPrompt({
    targetDescription,
    sampleX,
    sampleY,
    hasSamplePatch: samplePatchBase64.length > 0,
    massive,
  });

  if (geminiKey) {
    const envModels = (process.env.GEMINI_MODELS || 'gemini-3.8-flash,gemini-2.5-flash')
      .split(',')
      .map((m) => m.trim())
      .filter((m) => m && !m.includes('2.5-pro'));
    const modelList = Array.from(
      new Set([
        ...(preferredModel && preferredModel.startsWith('gemini-') && !preferredModel.includes('2.5-pro')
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
        samplePatchBase64,
        timeoutMs: primaryTimeoutMs,
      });
      return jsonResponse({ ok: true, elapsedMs: Date.now() - startMs, ...result }, 200);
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
        endpoint: 'https://openrouter.ai/api/v1/chat/completions',
        apiKey: openRouterKey,
        models: orModels,
        providerLabel: 'OpenRouter',
        extraHeaders: {
          'HTTP-Referer': 'https://aurascanoficial.netlify.app',
          'X-Title': 'AURA COUNT',
        },
        prompt,
        imageBase64,
        samplePatchBase64,
        massive,
        timeoutMs: fallbackTimeoutMs,
      });
      return jsonResponse({ ok: true, elapsedMs: Date.now() - startMs, ...result }, 200);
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
        endpoint: 'https://api.openai.com/v1/chat/completions',
        apiKey: openAiKey,
        models: oaiModels,
        providerLabel: 'OpenAI',
        prompt,
        imageBase64,
        samplePatchBase64,
        massive,
        timeoutMs: fallbackTimeoutMs,
      });
      return jsonResponse({ ok: true, elapsedMs: Date.now() - startMs, ...result }, 200);
    } catch (err) {
      trace.push(err.message);
    }
  }

  return jsonResponse(
    {
      ok: false,
      elapsedMs: Date.now() - startMs,
      error: `Motores no disponibles temporalmente: ${trace.join(' || ')}`,
    },
    502,
  );
};
