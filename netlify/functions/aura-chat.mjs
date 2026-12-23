export default async (req) => {
  const headers = {
    'Content-Type': 'application/json',
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Headers': 'Content-Type, x-aura-token',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
  };

  if (req.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers });
  }
  if (req.method !== 'POST') {
    return new Response(JSON.stringify({ error: 'Method not allowed' }), {
      status: 405,
      headers,
    });
  }

  const expectedToken = process.env.AURA_CLOUD_TOKEN || '';
  if (expectedToken) {
    const incoming = req.headers.get('x-aura-token') || '';
    if (incoming !== expectedToken) {
      return new Response(JSON.stringify({ error: 'Unauthorized' }), {
        status: 401,
        headers,
      });
    }
  }

  const apiKey = process.env.GEMINI_API_KEY || '';
  if (!apiKey) {
    return new Response(JSON.stringify({ error: 'Missing GEMINI_API_KEY' }), {
      status: 500,
      headers,
    });
  }

  try {
    const { query = '', context = '' } = await req.json();
    const model = process.env.GEMINI_CHAT_MODEL || 'gemini-2.5-flash';
    const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${apiKey}`;

    const resp = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        contents: [
          {
            parts: [
              {
                text: `Eres AURA AI, asistente personal y de negocios de AURA SCAN. Responde en español, claro, conciso y práctico usando este contexto real:\n${context}\nPregunta: ${query}`,
              },
            ],
          },
        ],
        generationConfig: { temperature: 0.35, maxOutputTokens: 420 },
      }),
    });

    if (!resp.ok) {
      return new Response(JSON.stringify({ error: 'Gemini upstream error' }), {
        status: 502,
        headers,
      });
    }

    const data = await resp.json();
    const reply = data?.candidates?.[0]?.content?.parts?.[0]?.text || '';
    return new Response(JSON.stringify({ reply }), { status: 200, headers });
  } catch (e) {
    return new Response(JSON.stringify({ error: String(e) }), {
      status: 500,
      headers,
    });
  }
};
