// ========================================
// Retrograde Celestial — App Logic
// ========================================

// ─── State ───
let ws = null;
let mediaStream = null;
let audioContext = null;
let analyserNode = null;
let processor = null;
let mediaRecorder = null;
let audioChunks = [];
let committed = [];
let partialText = '';
let animationId = null;
let isPolishing = false;
let currentHistoryId = null;
let historyRecords = [];
let templates = [];
let selectedTemplateId = null;

const API = '';  // same origin

const $ = id => document.getElementById(id);
const apiKeyInput = $('apiKey');
const langSelect = $('language');
const btnStart = $('btnStart');
const btnStop = $('btnStop');
const btnCopy = $('btnCopy');
const btnPolish = $('btnPolish');
const transcriptBody = $('transcriptBody');
const wordCountEl = $('wordCount');
const polishedBody = $('polishedBody');
const canvas = $('waveform');
const ctx = canvas.getContext('2d');

// Load saved API key
apiKeyInput.value = localStorage.getItem('xi-api-key') || '';

// ========================================
// Utilities
// ========================================
function log(msg, type = '') {
    const entry = document.createElement('div');
    entry.className = `log-entry ${type}`;
    entry.textContent = `[${new Date().toLocaleTimeString()}] ${msg}`;
    $('logBody').appendChild(entry);
    $('logBody').scrollTop = $('logBody').scrollHeight;
    console.log(`[${type || 'log'}] ${msg}`);
}

function togglePanel(id) {
    const el = $(id);
    el.classList.toggle('collapsed');
    const toggle = $(`${id}Toggle`);
    if (toggle) toggle.textContent = el.classList.contains('collapsed') ? '▼' : '▲';
}

function setStatus(text, dotClass = '') {
    $('statusText').textContent = text;
    $('statusDot').className = `status-dot ${dotClass}`;
}

function updatePolishButton() {
    btnPolish.disabled = committed.length === 0 || isPolishing;
}

function esc(text) {
    const d = document.createElement('div');
    d.textContent = text;
    return d.innerHTML;
}

// ========================================
// ElevenLabs Token
// ========================================
async function getToken(apiKey) {
    log('Fetching single-use token...', 'info');
    const resp = await fetch('https://api.elevenlabs.io/v1/single-use-token/realtime_scribe', {
        method: 'POST',
        headers: { 'xi-api-key': apiKey },
    });
    if (!resp.ok) {
        const err = await resp.text();
        throw new Error(`Token error (${resp.status}): ${err}`);
    }
    const data = await resp.json();
    log(`Got token: ${data.token.slice(0, 12)}...`, 'success');
    return data.token;
}

// ========================================
// Recording
// ========================================
async function startRecording() {
    const apiKey = apiKeyInput.value.trim();
    if (!apiKey) { alert('Please enter your ElevenLabs API key'); apiKeyInput.focus(); return; }
    localStorage.setItem('xi-api-key', apiKey);

    committed = [];
    partialText = '';
    audioChunks = [];
    currentHistoryId = null;
    renderTranscript();
    setStatus('Initializing...', '');
    polishedBody.innerHTML = '<span class="placeholder">Click ✨ Polish after recording...</span>';
    $('polishedWordCount').textContent = '';

    // 1. Microphone
    try {
        log('Requesting microphone...', 'info');
        mediaStream = await navigator.mediaDevices.getUserMedia({
            audio: { echoCancellation: true, noiseSuppression: true, sampleRate: 16000 }
        });
        log('Microphone granted ✓', 'success');
    } catch (err) {
        log(`Mic error: ${err.message}`, 'error');
        setStatus('Microphone denied', '');
        return;
    }

    // 2. MediaRecorder for audio backup (500ms chunks)
    try {
        mediaRecorder = new MediaRecorder(mediaStream, { mimeType: 'audio/webm;codecs=opus' });
    } catch {
        mediaRecorder = new MediaRecorder(mediaStream);
    }
    mediaRecorder.ondataavailable = (e) => {
        if (e.data.size > 0) audioChunks.push(e.data);
    };
    mediaRecorder.start(500);
    log('MediaRecorder started (500ms chunks)', 'info');

    // 3. Token
    let token;
    try {
        token = await getToken(apiKey);
    } catch (err) {
        log(`${err.message}`, 'error');
        setStatus('Token error — check API key', '');
        cleanupAudio();
        return;
    }

    // 4. AudioContext for PCM + waveform
    audioContext = new AudioContext({ sampleRate: 16000 });
    const source = audioContext.createMediaStreamSource(mediaStream);
    analyserNode = audioContext.createAnalyser();
    analyserNode.fftSize = 256;
    source.connect(analyserNode);
    processor = audioContext.createScriptProcessor(4096, 1, 1);
    source.connect(processor);
    processor.connect(audioContext.destination);

    // 5. WebSocket
    const lang = langSelect.value;
    let wsUrl = `wss://api.elevenlabs.io/v1/speech-to-text/realtime?token=${encodeURIComponent(token)}&encoding=pcm_16000&commit_strategy=vad&vad_silence_threshold_secs=2.0`;
    if (lang) wsUrl += `&language_code=${lang}`;

    log('Connecting WebSocket...', 'info');
    setStatus('Connecting...', '');
    ws = new WebSocket(wsUrl);

    ws.onopen = () => log('WebSocket connected ✓', 'success');

    ws.onmessage = (event) => {
        const data = JSON.parse(event.data);
        const type = data.type || data.message_type;
        switch (type) {
            case 'session_started':
                log(`Session started ✓ (${data.session_id.slice(0, 8)}...)`, 'success');
                setStatus('Recording — speak now!', 'recording');
                btnStart.disabled = true;
                btnStop.disabled = false;
                startWaveform();
                break;
            case 'partial_transcript':
                partialText = data.text || '';
                renderTranscript();
                break;
            case 'committed_transcript':
                const txt = (data.text || '').trim();
                if (txt) { committed.push(txt); log(`✓ "${txt}"`, 'success'); }
                partialText = '';
                renderTranscript();
                updatePolishButton();
                break;
            case 'auth_error':
                log(`Auth error: ${data.error}`, 'error');
                setStatus('Auth failed', '');
                stopRecording();
                return;
            case 'input_error':
                log(`Input: ${data.error}`, 'error');
                break;
            default:
                log(`${type}: ${data.error || data.message || JSON.stringify(data).slice(0, 100)}`);
        }
    };

    ws.onerror = () => log('WebSocket error', 'error');
    ws.onclose = (e) => log(`WebSocket closed (${e.code})`, 'info');

    // 6. Send PCM
    processor.onaudioprocess = (e) => {
        if (!ws || ws.readyState !== WebSocket.OPEN) return;
        const float32 = e.inputBuffer.getChannelData(0);
        const int16 = new Int16Array(float32.length);
        for (let i = 0; i < float32.length; i++) {
            const s = Math.max(-1, Math.min(1, float32[i]));
            int16[i] = s < 0 ? s * 0x8000 : s * 0x7FFF;
        }
        const bytes = new Uint8Array(int16.buffer);
        let binary = '';
        for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
        ws.send(JSON.stringify({
            message_type: 'input_audio_chunk',
            audio_base_64: btoa(binary),
            sample_rate: 16000,
        }));
    };
}

// ========================================
// Stop + save history
// ========================================
async function stopRecording() {
    btnStart.disabled = false;
    btnStop.disabled = true;
    btnCopy.disabled = committed.length === 0;
    updatePolishButton();
    setStatus('Saving...', '');
    stopWaveform();

    if (ws) { ws.close(); ws = null; }

    const audioBlob = await new Promise(resolve => {
        if (mediaRecorder && mediaRecorder.state !== 'inactive') {
            mediaRecorder.onstop = () => resolve(new Blob(audioChunks, { type: mediaRecorder.mimeType }));
            mediaRecorder.stop();
        } else {
            resolve(null);
        }
    });

    cleanupAudio();

    if (committed.length > 0) {
        await saveHistoryRecord(committed.join(' '), audioBlob);
    }

    setStatus('Stopped', '');
}

function cleanupAudio() {
    if (processor) { processor.disconnect(); processor = null; }
    if (mediaStream) { mediaStream.getTracks().forEach(t => t.stop()); mediaStream = null; }
    if (audioContext) { audioContext.close().catch(() => { }); audioContext = null; analyserNode = null; }
    mediaRecorder = null;
}

// ========================================
// History
// ========================================
async function saveHistoryRecord(transcript, audioBlob) {
    try {
        const formData = new FormData();
        formData.append('metadata', JSON.stringify({ transcript }));
        if (audioBlob) {
            formData.append('audio', audioBlob, 'recording.webm');
        }
        const resp = await fetch(`${API}/api/history`, { method: 'POST', body: formData });
        const record = await resp.json();
        currentHistoryId = record.id;
        log(`History saved: ${record.id.slice(0, 8)}...`, 'success');
        await loadHistory();
    } catch (err) {
        log(`History save error: ${err.message}`, 'error');
    }
}

async function loadHistory() {
    try {
        const resp = await fetch(`${API}/api/history`);
        historyRecords = await resp.json();
        renderHistory();
    } catch (err) {
        log(`History load error: ${err.message}`, 'error');
    }
}

function renderHistory() {
    const list = $('historyList');
    if (historyRecords.length === 0) {
        list.innerHTML = '<div class="history-empty">No recordings yet</div>';
        return;
    }
    list.innerHTML = historyRecords.map(r => {
        const time = new Date(r.createdAt).toLocaleString();
        const preview = (r.transcript || '').slice(0, 80) + ((r.transcript || '').length > 80 ? '...' : '');
        const active = r.id === currentHistoryId ? ' active' : '';
        return `<div class="history-item${active}" onclick="showHistoryDetail('${r.id}')">
            <div class="hi-time">${time}</div>
            <div class="hi-preview">${esc(preview)}</div>
            <div class="hi-badges">
                ${r.audioFile ? '<span class="badge badge-audio">🔊 audio</span>' : ''}
                ${r.polished ? '<span class="badge badge-polished">✨ polished</span>' : ''}
            </div>
        </div>`;
    }).join('');
}

function showHistoryDetail(id) {
    currentHistoryId = id;
    renderHistory();
    const r = historyRecords.find(h => h.id === id);
    if (!r) return;

    const detail = $('historyDetail');
    detail.classList.add('visible');
    detail.innerHTML = `
        <h4>📝 Transcript</h4>
        <div class="detail-text">${esc(r.transcript || 'No transcript')}</div>
        ${r.audioFile ? `<h4>🔊 Audio</h4><audio controls src="${API}/api/history/audio/${r.audioFile}"></audio>` : ''}
        ${r.polished ? `<h4>✨ Polished</h4><div class="detail-text">${esc(r.polished)}</div>` : ''}
        <div class="detail-actions">
            <button class="btn-polish btn-sm" onclick="repolishHistory('${id}')">✨ Re-polish</button>
            <button class="btn-copy btn-sm" onclick="copyText('${esc(r.transcript || '')}')">📋 Copy transcript</button>
            ${r.polished ? `<button class="btn-copy btn-sm" onclick="copyText(\`${esc(r.polished).replace(/`/g, '\\`')}\`)">📋 Copy polished</button>` : ''}
            <button class="btn-danger btn-sm" onclick="deleteHistory('${id}')">🗑️ Delete</button>
        </div>
    `;
}

async function repolishHistory(id) {
    const r = historyRecords.find(h => h.id === id);
    if (!r || !r.transcript) return;
    committed = [r.transcript];
    currentHistoryId = id;
    renderTranscript();
    updatePolishButton();
    await polishTranscript();
}

async function deleteHistory(id) {
    try {
        await fetch(`${API}/api/history/${id}`, { method: 'DELETE' });
        log(`Deleted history ${id.slice(0, 8)}...`, 'info');
        $('historyDetail').classList.remove('visible');
        $('historyDetail').innerHTML = '';
        currentHistoryId = null;
        await loadHistory();
    } catch (err) {
        log(`Delete error: ${err.message}`, 'error');
    }
}

async function clearAllHistory() {
    if (!confirm('Delete all history records?')) return;
    for (const r of historyRecords) {
        await fetch(`${API}/api/history/${r.id}`, { method: 'DELETE' });
    }
    $('historyDetail').classList.remove('visible');
    currentHistoryId = null;
    await loadHistory();
    log('All history cleared', 'info');
}

function copyText(text) {
    navigator.clipboard.writeText(text);
}

// ========================================
// Transcript rendering
// ========================================
function renderTranscript() {
    let html = '';
    if (committed.length === 0 && !partialText) {
        html = '<span class="placeholder">Speak to see your words here...</span>';
    } else {
        committed.forEach(seg => { html += `<span class="committed">${esc(seg)} </span>`; });
        if (partialText) html += `<span class="partial">${esc(partialText)}</span>`;
    }
    transcriptBody.innerHTML = html;
    transcriptBody.scrollTop = transcriptBody.scrollHeight;
    const allText = committed.join(' ') + ' ' + partialText;
    const words = allText.trim().split(/\s+/).filter(w => w.length > 0);
    wordCountEl.textContent = `${words.length} word${words.length !== 1 ? 's' : ''}`;
}

// ========================================
// Copy
// ========================================
function copyTranscript() {
    navigator.clipboard.writeText(committed.join(' ')).then(() => {
        btnCopy.innerHTML = '✅';
        setTimeout(() => { btnCopy.innerHTML = '📋'; }, 1500);
    });
}

function copyPolished() {
    navigator.clipboard.writeText(polishedBody.textContent).then(() => {
        $('btnCopyPolished').innerHTML = '✅';
        setTimeout(() => { $('btnCopyPolished').innerHTML = '📋'; }, 1500);
    });
}

// ========================================
// Polish with ChatJimmy
// ========================================
async function polishTranscript() {
    const rawText = committed.join(' ').trim();
    if (!rawText) { alert('No transcript to polish'); return; }

    const tmpl = templates.find(t => t.id === selectedTemplateId) || templates[0];
    const prompt = tmpl ? tmpl.prompt : '{{user_message}}';
    const userMessage = prompt.replace(/\{\{user_message\}\}/g, rawText);

    log('Polishing via ChatJimmy...', 'info');
    console.log('[Polish] Template:', tmpl?.name);
    console.log('[Polish] Prompt:\n', userMessage);
    isPolishing = true;
    btnPolish.disabled = true;
    btnPolish.classList.add('streaming');
    btnPolish.innerHTML = '⏳';
    polishedBody.innerHTML = '<span class="streaming-cursor"></span>';

    try {
        const resp = await fetch(`${API}/api/chat`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
                messages: [{ role: 'user', content: userMessage }],
                chatOptions: { selectedModel: 'llama3.1-8B' },
            }),
        });

        if (!resp.ok) {
            const errText = await resp.text();
            throw new Error(`ChatJimmy error (${resp.status}): ${errText}`);
        }

        const reader = resp.body.getReader();
        const decoder = new TextDecoder();
        let polished = '';

        while (true) {
            const { done, value } = await reader.read();
            if (done) break;
            let chunk = decoder.decode(value, { stream: true });
            const statsIdx = chunk.indexOf('<|stats|>');
            if (statsIdx !== -1) chunk = chunk.slice(0, statsIdx);
            if (chunk) {
                polished += chunk;
                polishedBody.innerHTML = esc(polished) + '<span class="streaming-cursor"></span>';
                polishedBody.scrollTop = polishedBody.scrollHeight;
            }
        }

        polished = polished.trim();
        polishedBody.innerHTML = esc(polished);
        const words = polished.split(/\s+/).filter(w => w.length > 0);
        $('polishedWordCount').textContent = `${words.length} word${words.length !== 1 ? 's' : ''}`;
        log('Polish complete ✓', 'success');

        // Save polished text to history
        if (currentHistoryId) {
            try {
                await fetch(`${API}/api/history/${currentHistoryId}`, {
                    method: 'PATCH',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ polished }),
                });
                log('Polished text saved to history ✓', 'success');
                await loadHistory();
                showHistoryDetail(currentHistoryId);
            } catch (e) {
                log(`Failed to update history: ${e.message}`, 'error');
            }
        }

    } catch (err) {
        log(`Polish error: ${err.message}`, 'error');
        polishedBody.innerHTML = `<span style="color:var(--red);">Error: ${esc(err.message)}</span>`;
    } finally {
        isPolishing = false;
        btnPolish.classList.remove('streaming');
        updatePolishButton();
        btnPolish.innerHTML = '✨ Polish';
    }
}

// ========================================
// Prompt Templates
// ========================================
async function loadTemplates() {
    try {
        const resp = await fetch(`${API}/api/templates`);
        templates = await resp.json();
        renderTemplateSelect();
    } catch (err) {
        log(`Templates load error: ${err.message}`, 'error');
    }
}

function renderTemplateSelect() {
    const sel = $('templateSelect');
    sel.innerHTML = templates.map(t =>
        `<option value="${t.id}" ${t.id === selectedTemplateId ? 'selected' : ''}>${esc(t.name)}</option>`
    ).join('');
    if (!selectedTemplateId && templates.length > 0) selectedTemplateId = templates[0].id;
    onTemplateSelect();
}

function onTemplateSelect() {
    const sel = $('templateSelect');
    selectedTemplateId = sel.value;
    const tmpl = templates.find(t => t.id === selectedTemplateId);
    if (tmpl) {
        $('templateName').value = tmpl.name;
        $('promptTextarea').value = tmpl.prompt;
    }
}

async function saveTemplate() {
    const tmpl = templates.find(t => t.id === selectedTemplateId);
    const name = $('templateName').value.trim() || 'Untitled';
    const prompt = $('promptTextarea').value;

    if (tmpl) {
        await fetch(`${API}/api/templates/${tmpl.id}`, {
            method: 'PUT',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ name, prompt }),
        });
        log(`Template "${name}" saved ✓`, 'success');
    } else {
        const resp = await fetch(`${API}/api/templates`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ name, prompt }),
        });
        const created = await resp.json();
        selectedTemplateId = created.id;
        log(`Template "${name}" created ✓`, 'success');
    }
    await loadTemplates();
}

async function newTemplate() {
    const resp = await fetch(`${API}/api/templates`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ name: 'New Template', prompt: '{{user_message}}' }),
    });
    const created = await resp.json();
    selectedTemplateId = created.id;
    log('New template created', 'info');
    await loadTemplates();
}

async function deleteTemplate() {
    if (templates.length <= 1) { alert('Cannot delete the last template'); return; }
    const tmpl = templates.find(t => t.id === selectedTemplateId);
    if (!tmpl || !confirm(`Delete "${tmpl.name}"?`)) return;
    await fetch(`${API}/api/templates/${tmpl.id}`, { method: 'DELETE' });
    selectedTemplateId = null;
    log(`Template "${tmpl.name}" deleted`, 'info');
    await loadTemplates();
}

// ========================================
// Waveform
// ========================================
function startWaveform() {
    const dpr = window.devicePixelRatio || 1;
    canvas.width = canvas.offsetWidth * dpr;
    canvas.height = canvas.offsetHeight * dpr;
    ctx.scale(dpr, dpr);
    const W = canvas.offsetWidth, H = canvas.offsetHeight;
    const barCount = 64, barW = W / barCount - 1;

    function draw() {
        if (!analyserNode) return;
        const data = new Uint8Array(analyserNode.frequencyBinCount);
        analyserNode.getByteFrequencyData(data);
        ctx.clearRect(0, 0, W, H);
        for (let i = 0; i < barCount; i++) {
            const idx = Math.floor(i * data.length / barCount);
            const v = data[idx] / 255;
            const h = Math.max(2, v * H * 0.9);
            const hue = 240 + (i / barCount) * 60;
            ctx.fillStyle = `hsl(${hue}, ${70 + v * 30}%, ${30 + v * 40}%)`;
            ctx.fillRect(i * (barW + 1), (H - h) / 2, barW, h);
        }
        animationId = requestAnimationFrame(draw);
    }
    draw();
}

function stopWaveform() {
    if (animationId) { cancelAnimationFrame(animationId); animationId = null; }
    ctx.clearRect(0, 0, canvas.width, canvas.height);
}

// ========================================
// Keyboard shortcut
// ========================================
document.addEventListener('keydown', (e) => {
    if (e.code === 'Space' && (e.metaKey || e.ctrlKey)) {
        e.preventDefault();
        btnStart.disabled ? stopRecording() : startRecording();
    }
});

window.addEventListener('resize', () => { if (animationId) startWaveform(); });

// ========================================
// Init
// ========================================
(async function init() {
    await loadTemplates();
    await loadHistory();
})();
