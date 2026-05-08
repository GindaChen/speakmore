#!/usr/bin/env node
// Retrograde Celestial — Local server
// Serves static files, proxies ChatJimmy, stores history & templates
// Usage: node proxy.js

const http = require('http');
const https = require('https');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const PORT = 3457;
const TARGET = 'https://chatjimmy.ai';
const WEB_DIR = __dirname;
const DATA_DIR = path.join(WEB_DIR, 'data');
const HISTORY_DIR = path.join(DATA_DIR, 'history');
const TEMPLATES_FILE = path.join(DATA_DIR, 'templates.json');

// Ensure data dirs exist
fs.mkdirSync(HISTORY_DIR, { recursive: true });

// Default prompt templates
const DEFAULT_TEMPLATES = [
    {
        id: 'default-polish',
        name: 'Polish (grammar)',
        prompt: 'You are an expert editor. The user will provide a raw voice transcription. Polish it: fix grammar, punctuation, remove filler words, improve clarity and readability. Keep the original meaning, tone, and language intact. Output ONLY the polished text, no explanations.\n\n{{user_message}}',
        createdAt: new Date().toISOString(),
    },
];

function loadTemplates() {
    if (!fs.existsSync(TEMPLATES_FILE)) {
        fs.writeFileSync(TEMPLATES_FILE, JSON.stringify(DEFAULT_TEMPLATES, null, 2));
    }
    return JSON.parse(fs.readFileSync(TEMPLATES_FILE, 'utf8'));
}

function saveTemplates(templates) {
    fs.writeFileSync(TEMPLATES_FILE, JSON.stringify(templates, null, 2));
}

// MIME types
const MIME = {
    '.html': 'text/html', '.css': 'text/css', '.js': 'application/javascript',
    '.json': 'application/json', '.png': 'image/png', '.svg': 'image/svg+xml',
    '.webm': 'audio/webm', '.wav': 'audio/wav', '.ico': 'image/x-icon',
};

function cors(res) {
    res.setHeader('Access-Control-Allow-Origin', '*');
    res.setHeader('Access-Control-Allow-Methods', 'GET, POST, PUT, PATCH, DELETE, OPTIONS');
    res.setHeader('Access-Control-Allow-Headers', 'Content-Type');
}

function jsonResponse(res, code, data) {
    cors(res);
    res.writeHead(code, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify(data));
}

function readBody(req) {
    return new Promise((resolve, reject) => {
        const chunks = [];
        req.on('data', c => chunks.push(c));
        req.on('end', () => resolve(Buffer.concat(chunks)));
        req.on('error', reject);
    });
}

const server = http.createServer(async (req, res) => {
    cors(res);
    const url = new URL(req.url, `http://localhost:${PORT}`);
    const pathname = url.pathname;

    if (req.method === 'OPTIONS') {
        res.writeHead(204);
        return res.end();
    }

    // ─── ChatJimmy proxy ───
    if (pathname === '/api/chat' && req.method === 'POST') {
        const body = await readBody(req);
        const proxyUrl = new URL('/api/chat', TARGET);
        const proxyReq = https.request(proxyUrl, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', 'Content-Length': body.length },
        }, proxyRes => {
            res.writeHead(proxyRes.statusCode, {
                'Content-Type': proxyRes.headers['content-type'] || 'text/plain',
                'Access-Control-Allow-Origin': '*',
            });
            proxyRes.pipe(res);
        });
        proxyReq.on('error', err => {
            res.writeHead(502, { 'Content-Type': 'text/plain', 'Access-Control-Allow-Origin': '*' });
            res.end(`Proxy error: ${err.message}`);
        });
        proxyReq.write(body);
        proxyReq.end();
        return;
    }

    // ─── History: list ───
    if (pathname === '/api/history' && req.method === 'GET') {
        const files = fs.readdirSync(HISTORY_DIR).filter(f => f.endsWith('.json'));
        const records = files.map(f => {
            try { return JSON.parse(fs.readFileSync(path.join(HISTORY_DIR, f), 'utf8')); }
            catch { return null; }
        }).filter(Boolean).sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));
        return jsonResponse(res, 200, records);
    }

    // ─── History: create ───
    if (pathname === '/api/history' && req.method === 'POST') {
        const body = await readBody(req);
        const contentType = req.headers['content-type'] || '';

        if (contentType.includes('application/json')) {
            // JSON-only save (no audio)
            const data = JSON.parse(body.toString());
            const id = data.id || crypto.randomUUID();
            const record = { id, createdAt: new Date().toISOString(), ...data };
            fs.writeFileSync(path.join(HISTORY_DIR, `${id}.json`), JSON.stringify(record, null, 2));
            return jsonResponse(res, 201, record);
        }

        // Multipart: parse boundary
        const boundary = contentType.split('boundary=')[1];
        if (!boundary) return jsonResponse(res, 400, { error: 'Missing boundary' });

        const parts = parseMultipart(body, boundary);
        const id = crypto.randomUUID();
        let meta = { id, createdAt: new Date().toISOString() };

        for (const part of parts) {
            if (part.name === 'metadata') {
                Object.assign(meta, JSON.parse(part.data.toString()));
                meta.id = id;
            } else if (part.name === 'audio') {
                const ext = part.filename?.split('.').pop() || 'webm';
                const audioFile = `${id}.${ext}`;
                fs.writeFileSync(path.join(HISTORY_DIR, audioFile), part.data);
                meta.audioFile = audioFile;
            }
        }

        fs.writeFileSync(path.join(HISTORY_DIR, `${id}.json`), JSON.stringify(meta, null, 2));
        return jsonResponse(res, 201, meta);
    }

    // ─── History: update (PATCH) ───
    const historyMatch = pathname.match(/^\/api\/history\/([^/]+)$/);
    if (historyMatch && req.method === 'PATCH') {
        const id = historyMatch[1];
        const filePath = path.join(HISTORY_DIR, `${id}.json`);
        if (!fs.existsSync(filePath)) return jsonResponse(res, 404, { error: 'Not found' });

        const existing = JSON.parse(fs.readFileSync(filePath, 'utf8'));
        const updates = JSON.parse((await readBody(req)).toString());
        const merged = { ...existing, ...updates, id };
        fs.writeFileSync(filePath, JSON.stringify(merged, null, 2));
        return jsonResponse(res, 200, merged);
    }

    // ─── History: delete ───
    if (historyMatch && req.method === 'DELETE') {
        const id = historyMatch[1];
        const jsonPath = path.join(HISTORY_DIR, `${id}.json`);
        if (fs.existsSync(jsonPath)) {
            const record = JSON.parse(fs.readFileSync(jsonPath, 'utf8'));
            fs.unlinkSync(jsonPath);
            if (record.audioFile) {
                const audioPath = path.join(HISTORY_DIR, record.audioFile);
                if (fs.existsSync(audioPath)) fs.unlinkSync(audioPath);
            }
        }
        return jsonResponse(res, 200, { ok: true });
    }

    // ─── History: serve audio file ───
    if (pathname.startsWith('/api/history/audio/')) {
        const filename = path.basename(pathname);
        const filePath = path.join(HISTORY_DIR, filename);
        if (!fs.existsSync(filePath)) { res.writeHead(404); return res.end('Not found'); }
        const ext = path.extname(filename);
        cors(res);
        res.writeHead(200, { 'Content-Type': MIME[ext] || 'application/octet-stream' });
        fs.createReadStream(filePath).pipe(res);
        return;
    }

    // ─── Templates: list ───
    if (pathname === '/api/templates' && req.method === 'GET') {
        return jsonResponse(res, 200, loadTemplates());
    }

    // ─── Templates: create ───
    if (pathname === '/api/templates' && req.method === 'POST') {
        const templates = loadTemplates();
        const data = JSON.parse((await readBody(req)).toString());
        const t = { id: crypto.randomUUID(), name: data.name || 'Untitled', prompt: data.prompt || '', createdAt: new Date().toISOString() };
        templates.push(t);
        saveTemplates(templates);
        return jsonResponse(res, 201, t);
    }

    // ─── Templates: update ───
    const tmplMatch = pathname.match(/^\/api\/templates\/([^/]+)$/);
    if (tmplMatch && req.method === 'PUT') {
        const id = tmplMatch[1];
        const templates = loadTemplates();
        const idx = templates.findIndex(t => t.id === id);
        if (idx === -1) return jsonResponse(res, 404, { error: 'Not found' });
        const updates = JSON.parse((await readBody(req)).toString());
        templates[idx] = { ...templates[idx], ...updates, id };
        saveTemplates(templates);
        return jsonResponse(res, 200, templates[idx]);
    }

    // ─── Templates: delete ───
    if (tmplMatch && req.method === 'DELETE') {
        const id = tmplMatch[1];
        let templates = loadTemplates();
        templates = templates.filter(t => t.id !== id);
        saveTemplates(templates);
        return jsonResponse(res, 200, { ok: true });
    }

    // ─── Static files ───
    let filePath = pathname === '/' ? '/index.html' : pathname;
    filePath = path.join(WEB_DIR, filePath);
    filePath = path.resolve(filePath);

    // Security: don't serve outside WEB_DIR
    if (!filePath.startsWith(WEB_DIR)) { res.writeHead(403); return res.end('Forbidden'); }

    if (fs.existsSync(filePath) && fs.statSync(filePath).isFile()) {
        const ext = path.extname(filePath);
        res.writeHead(200, { 'Content-Type': MIME[ext] || 'application/octet-stream' });
        fs.createReadStream(filePath).pipe(res);
    } else {
        res.writeHead(404, { 'Content-Type': 'text/plain' });
        res.end('Not found');
    }
});

// ─── Multipart parser (minimal) ───
function parseMultipart(buffer, boundary) {
    const sep = Buffer.from(`--${boundary}`);
    const parts = [];
    let start = buffer.indexOf(sep) + sep.length;

    while (start < buffer.length) {
        const end = buffer.indexOf(sep, start);
        if (end === -1) break;
        const slice = buffer.slice(start, end);

        // Find header/body separator (double CRLF)
        const headerEnd = slice.indexOf('\r\n\r\n');
        if (headerEnd === -1) { start = end + sep.length; continue; }

        const headers = slice.slice(0, headerEnd).toString();
        // Trim trailing \r\n from body
        let body = slice.slice(headerEnd + 4);
        if (body[body.length - 2] === 0x0d && body[body.length - 1] === 0x0a) {
            body = body.slice(0, body.length - 2);
        }

        const nameMatch = headers.match(/name="([^"]+)"/);
        const filenameMatch = headers.match(/filename="([^"]+)"/);
        parts.push({
            name: nameMatch?.[1],
            filename: filenameMatch?.[1],
            data: body,
        });

        start = end + sep.length;
    }
    return parts;
}

server.listen(PORT, () => {
    console.log(`\n✨ Retrograde Celestial server running on http://localhost:${PORT}`);
    console.log(`   📂 Serving static files from: ${WEB_DIR}`);
    console.log(`   💾 Data stored in: ${DATA_DIR}`);
    console.log(`   🔗 ChatJimmy proxy: POST /api/chat → ${TARGET}/api/chat\n`);
});
