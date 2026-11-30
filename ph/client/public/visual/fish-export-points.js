/* PH CHEATS — validação obrigatória de licença antes de criar qualquer arquivo. */
(() => {
  const API_BASE = 'https://api-production-182c.up.railway.app';
  const KEY_STORAGE = 'ph-cheats-license-key';
  const DEVICE_STORAGE = 'ph-cheats-device-id';
  const PACKAGE_NAME = 'ph.cheats.visual';
  const APP_VERSION = '1.0';

  function deviceId() {
    let id = localStorage.getItem(DEVICE_STORAGE);
    if (!id) {
      id = `web-${crypto.randomUUID ? crypto.randomUUID() : Math.random().toString(36).slice(2)}`;
      localStorage.setItem(DEVICE_STORAGE, id);
    }
    return id;
  }

  function installStyles() {
    const style = document.createElement('style');
    style.textContent = `
      #ph-key-dialog{border:1px solid #38bdf8;border-radius:18px;padding:0;background:linear-gradient(180deg,#0f172a,#020617);color:#e5edff;box-shadow:0 30px 100px #0009;max-width:420px;width:calc(100% - 32px)}
      #ph-key-dialog::backdrop{background:#020617cc;backdrop-filter:blur(8px)}
      #ph-key-dialog .ph-key-card{padding:24px}
      #ph-key-dialog h2{margin:0 0 8px;color:#38bdf8;font-size:22px}
      #ph-key-dialog p{margin:0 0 16px;color:#cbd5e1;line-height:1.5}
      #ph-key-dialog input{width:100%;box-sizing:border-box;border:1px solid #475569;border-radius:10px;background:#111827;color:#fff;padding:13px;font-size:16px;outline:none}
      #ph-key-dialog input:focus{border-color:#38bdf8;box-shadow:0 0 0 3px #38bdf833}
      #ph-key-dialog .ph-key-actions{display:flex;gap:10px;margin-top:16px}
      #ph-key-dialog button{flex:1;border:0;border-radius:10px;padding:12px;font-weight:700;cursor:pointer}
      #ph-key-submit{background:#16a34a;color:#fff}.ph-key-cancel{background:#334155;color:#e5edff}
      #ph-key-error{min-height:20px;margin-top:10px!important;color:#fca5a5!important;font-size:13px}
    `;
    document.head.append(style);
  }

  function createDialog() {
    installStyles();
    const dialog = document.createElement('dialog');
    dialog.id = 'ph-key-dialog';
    dialog.innerHTML = `<div class="ph-key-card">
      <h2>Ativar PH CHEATS</h2>
      <p>Digite uma key válida para liberar a criação e o download do arquivo mod.</p>
      <input id="ph-key-input" type="text" autocomplete="off" autocapitalize="characters" spellcheck="false" placeholder="Ex.: EXTERNAL-XXXXXXXXXXXXXXX">
      <p id="ph-key-error" aria-live="polite"></p>
      <div class="ph-key-actions"><button type="button" class="ph-key-cancel">Cancelar</button><button type="button" id="ph-key-submit">Validar key</button></div>
    </div>`;
    document.body.append(dialog);
    dialog.querySelector('.ph-key-cancel').addEventListener('click', () => dialog.close());
    return dialog;
  }

  async function validate(rawKey) {
    const key = String(rawKey || '').trim();
    if (!key) throw new Error('Digite sua key.');
    const response = await fetch(`${API_BASE}/api/license/validate`, {
      method: 'POST',
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: JSON.stringify({key, device_id: deviceId(), package: PACKAGE_NAME, app_version: APP_VERSION}),
    });
    let data = {};
    try { data = await response.json(); } catch {}
    if (!response.ok || data.valid !== true) throw new Error(data.message || 'Key inválida ou expirada.');
    localStorage.setItem(KEY_STORAGE, key);
    return {key, expiresAt: data.expiresAt || null};
  }

  async function requestKey() {
    const dialog = document.getElementById('ph-key-dialog') || createDialog();
    const input = dialog.querySelector('#ph-key-input');
    const error = dialog.querySelector('#ph-key-error');
    const submit = dialog.querySelector('#ph-key-submit');
    const stored = localStorage.getItem(KEY_STORAGE);
    input.value = stored || '';
    error.textContent = '';
    dialog.showModal();
    input.focus();
    return new Promise((resolve, reject) => {
      let settled = false;
      const finish = (fn, value) => { if (settled) return; settled = true; dialog.removeEventListener('close', onClose); fn(value); };
      const onClose = () => finish(reject, new Error('Validação cancelada.'));
      const run = async () => {
        submit.disabled = true; input.disabled = true; error.textContent = 'Validando key…';
        try { const result = await validate(input.value); dialog.close(); finish(resolve, result); }
        catch (err) { error.textContent = err.message || 'Não foi possível validar a key.'; submit.disabled = false; input.disabled = false; input.focus(); }
      };
      dialog.addEventListener('close', onClose);
      submit.onclick = run;
      input.onkeydown = event => { if (event.key === 'Enter') run(); };
    });
  }

  window.fishCheckExport = async count => {
    const stored = localStorage.getItem(KEY_STORAGE);
    let license;
    try { license = await validate(stored); }
    catch { license = await requestKey(); }
    const heading = document.getElementById('fish-mod-turns');
    if (heading) heading.textContent = license.expiresAt ? `Key ativa até ${new Date(license.expiresAt).toLocaleDateString('pt-BR')}` : 'Key PH CHEATS validada';
    return {id: `ph-${crypto.randomUUID ? crypto.randomUUID() : Date.now()}`, user: license.key, count: Number(count) || 1};
  };
  window.fishChargeExport = async ticket => {
    if (!ticket || !ticket.user) throw new Error('Key não validada.');
    return true;
  };
})();
