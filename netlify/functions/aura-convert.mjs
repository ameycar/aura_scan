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

function buildConvertPrompt(targetFormat) {
  if (targetFormat === 'xlsx') {
    return `Eres un motor de extracción de datos contables y tablas a Excel de precisión profesional.
Analiza la imagen y extrae TODA la información estructurada en formato de tablas limpias.

REGLAS ESTRICTAS:
1. Transcribe cada texto, código, fecha y número con fidelidad exacta (sin inventar cifras).
2. Si hay una o más tablas, devuelve cada una como un bloque {"type":"table","rows":[["Encabezado 1","Encabezado 2"],["Dato 1","120.50"]]}.
3. Si el documento es una factura, boleta, recibo o lista sin líneas dibujadas, organízalo en una tabla limpia con columnas claras (ej. Descripción, Cantidad, Precio, Subtotal) más una tabla superior de cabecera (Emisor, RUC/NIT, Fecha, Nro) si aplica.
4. No devuelvas bloques "visual" para Excel.
5. Responde SOLO JSON válido con esta estructura exacta:
{"title":"titulo corto","orientation":"portrait","blocks":[{"type":"table","rows":[["Col1","Col2"],["Val1","Val2"]]}]}`;
  }

  const formatNote =
    targetFormat === 'pptx'
      ? 'El archivo final se abrirá en PowerPoint y Canva para editar cada bloque y cada imagen por separado.'
      : 'El archivo final es un documento de Microsoft Word (.docx) editable listo para modificar y volver a imprimir.';

  return `Eres un motor de reconstrucción documental de alta fidelidad (nivel CamScanner Pro).
${formatNote}

INSTRUCCIONES ESTRICTAS:
1. Recorre el documento en orden exacto de lectura de ARRIBA hacia ABAJO.
2. Transcribe TODO el texto visible con ortografía exacta (tildes, ñ, fechas, números, RUC, montos, encabezados, pies de página).
3. Clasifica cada elemento en "blocks":
   - "heading": títulos o membretes principales ("level": 1 para título principal, 2 para subtítulo, "align": "left"|"center"|"right", "bold": true).
   - "paragraph": párrafos normales ("align": "left"|"center"|"right", "bold": true|false).
   - "list_item": viñetas o ítems numerados.
   - "table": cualquier cuadro o tabla con "rows": [["Celda1","Celda2"],...].
   - "visual": MUY IMPORTANTE — detecta CADA logotipo/membrete gráfico ("visualKind":"logo"), firma manuscrita ("visualKind":"signature"), sello de tinta ("visualKind":"stamp") o fotografía/código QR ("visualKind":"photo") y devuelve su caja exacta "box_2d":[ymin,xmin,ymax,xmax] (enteros 0..1000) y su "align" ("left"|"center"|"right").
4. NO omitas logos, sellos ni firmas si existen en la hoja; ajusta "box_2d" con un pequeño margen limpio alrededor de ellos sin cortar letras ni trazos.
5. Indica "orientation": "landscape" solo si la hoja es claramente horizontal; de lo contrario "portrait".
6. Responde SOLO JSON válido:
{"title":"nombre corto","orientation":"portrait","blocks":[{"type":"visual","visualKind":"logo","align":"left","box_2d":[20,40,120,260]},{"type":"heading","level":1,"align":"center","bold":true,"text":"TITULO"},{"type":"paragraph","align":"left","bold":false,"text":"Contenido..."},{"type":"table","rows":[["Item","Monto"],["Servicio","100.00"]]},{"type":"visual","visualKind":"signature","align":"center","box_2d":[780,320,900,680]}]}`;
}

function extractJsonText(text) {
  let clean = (text || '').trim();
  if (clean.startsWith('```')) {
    clean = clean
      .replace(/^```(?:json)?\s*/i, '')
      .replace(/\s*```$/i, '')
      .trim();
  }
  const first = clean.indexOf('{');
  const last = clean.lastIndexOf('}');
  if (first !== -1 && last > first) {
    return clean.slice(first, last + 1);
  }
  return clean;
}

function sanitizeResult(parsed) {
  const rawBlocks = Array.isArray(parsed?.blocks) ? parsed.blocks : [];
  const blocks = [];

  for (const b of rawBlocks) {
    if (!b || typeof b !== 'object') continue;
    const type = String(b.type || '').trim().toLowerCase();
    const align = ['left', 'center', 'right'].includes(String(b.align || '').toLowerCase())
      ? String(b.align).toLowerCase()
      : 'left';

    if (type === 'table' && Array.isArray(b.rows)) {
      const rows = b.rows
        .filter((r) => Array.isArray(r) && r.length > 0)
        .map((r) => r.map((c) => String(c ?? '').trim()));
      if (rows.length > 0) {
        blocks.push({ type: 'table', rows });
      }
      continue;
    }

    if (type === 'visual' && Array.isArray(b.box_2d) && b.box_2d.length === 4) {
      const vals = b.box_2d.map(Number);
      if (!vals.some(Number.isNaN)) {
        const ymin = Math.min(vals[0], vals[2]);
        const ymax = Math.max(vals[0], vals[2]);
        const xmin = Math.min(vals[1], vals[3]);
        const xmax = Math.max(vals[1], vals[3]);
        const rawKind = String(b.visualKind || 'photo').trim().toLowerCase();
        const visualKind = ['logo', 'signature', 'stamp', 'photo'].includes(rawKind)
          ? rawKind
          : 'photo';
        blocks.push({
          type: 'visual',
          visualKind,
          align,
          box_2d: [ymin, xmin, ymax, xmax],
        });
      }
      continue;
    }

    const text = String(b.text || '').trim();
    if (!text) continue;

    if (type === 'heading') {
      blocks.push({
        type: 'heading',
        level: Number(b.level) === 2 ? 2 : 1,
        align,
        bold: true,
        text,
      });
    } else if (type === 'list_item') {
      blocks.push({
        type: 'list_item',
        align: 'left',
        bold: Boolean(b.bold),
        text,
      });
    } else {
      blocks.push({
        type: 'paragraph',
        align,
        bold: Boolean(b.bold),
        text,
      });
    }
  }

  return {
    title: String(parsed?.title || 'Documento AURA').trim(),
    orientation: parsed?.orientation === 'landscape' ? 'landscape' : 'portrait',
    blocks,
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
    const parts = [
      { text: prompt },
      { inline_data: { mime_type: 'image/jpeg', data: imageBase64 } },
    ];
    const baseGenConfig = {
      temperature: 0.1,
      maxOutputTokens: 4096,
      responseMimeType: 'application/json',
    };
    const url = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent`;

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
          errors.push(`gemini/${model}: HTTP ${resp.status}`);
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
          ...sanitizeResult(parsed),
          engineUsed: `Gemini (${model})`,
        };
      } catch (err) {
        const isTimeout = err?.name === 'AbortError';
        errors.push(`gemini/${model}: ${isTimeout ? `timeout (${timeoutMs}ms)` : String(err)}`);
        if (isTimeout) throw new Error(errors.join(' | '));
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
  timeoutMs,
}) {
  const errors = [];

  for (const model of models) {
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
            temperature: 0.1,
            max_tokens: 3500,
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
          }),
        },
        timeoutMs,
      );

      if (!resp.ok) {
        errors.push(`${providerLabel}/${model}: HTTP ${resp.status}`);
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
        ...sanitizeResult(parsed),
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
  if (!imageBase64 || imageBase64.length > 5_500_000) {
    return jsonResponse({ ok: false, error: 'Imagen vacía o demasiado grande.' }, 400);
  }

  const targetFormat = ['docx', 'xlsx', 'pptx'].includes(body?.targetFormat)
    ? body.targetFormat
    : 'docx';
  const preferredModel = String(body?.preferredModel || '').trim();
  const prompt = buildConvertPrompt(targetFormat);

  const geminiKey = (process.env.GEMINI_API_KEY || '').trim();
  const openRouterKey = (process.env.OPENROUTER_API_KEY || '').trim();
  const openAiKey = (process.env.OPENAI_API_KEY || '').trim();

  const primaryTimeoutMs = Math.max(Number(process.env.PRIMARY_TIMEOUT_MS || 12000), 12000);
  const fallbackTimeoutMs = Number(process.env.FALLBACK_TIMEOUT_MS || 10000);

  const trace = [];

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
          'X-Title': 'AURA CONVERT',
        },
        prompt,
        imageBase64,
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
      error: `No se pudo procesar el documento: ${trace.join(' || ')}`,
    },
    502,
  );
};
