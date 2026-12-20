'use strict';
const $ = id => document.getElementById(id);
let token = sessionStorage.getItem('nestory') || '';
let busy = false, lastState = '', timer;
const node = (tag, text) => {
  const el = document.createElement(tag);
  el.textContent = text;
  return el;
};
function notice(text) {
  clearTimeout(timer);
  $('notice').textContent = text;
  timer = setTimeout(() => $('notice').textContent = '', 5500);
}
function showSession(value) {
  token = value;
  sessionStorage.setItem('nestory', token);
  $('login').hidden = !!token;
  $('space').hidden = $('logout').hidden = !token;
  lastState = '';
  $('list').replaceChildren();
  $('history').replaceChildren();
}
async function api(path, options = {}) {
  const headers = new Headers(options.headers);
  if (token) headers.set('Authorization', 'Bearer ' + token);
  const response = await fetch(path, {...options, headers});
  if (response.status === 401) {
    showSession('');
    throw Error('连接已过期，请重新配对');
  }
  if (!response.ok) {
    if (response.status === 403) throw Error('配对码无效或已过期，请在 Mac 上重新生成');
    const error = await response.json().catch(() => ({}));
    throw Error(typeof error.detail === 'string' ? error.detail : '请求失败，请检查 Mac 连接');
  }
  return response.json();
}
function describe(size) {
  if (size < 1024) return size + ' B';
  if (size < 1048576) return (size / 1024).toFixed(1) + ' KB';
  return (size / 1048576).toFixed(1) + ' MB';
}
async function refresh() {
  if (!token || document.hidden || busy) return;
  const current = token;
  const state = await api('/state');
  const key = JSON.stringify(state);
  if (current !== token || key === lastState) return;
  lastState = key;
  $('total').textContent = state.files.length;
  $('list').replaceChildren(...state.files.map(f => {
    const row = node('div', '');
    row.className = 'file';
    const label = node('div', f.name);
    label.append(node('small', describe(f.size) + ' · ' + new Date(f.date * 1000).toLocaleDateString()));
    const download = node('button', '下载');
    download.onclick = async () => {
      try {
        const ticket = await api('/ticket?name=' + encodeURIComponent(f.name), {method:'POST'});
        location.assign(ticket.url);
      } catch (e) { notice(e.message); }
    };
    row.append(label, download);
    return row;
  }));
  if (!state.files.length) $('list').append(node('p', '还没有文件。把文件放进 Mac 的共享文件夹，即可在这里下载。'));
  $('history').replaceChildren(...state.texts.reverse().map(m => {
    const row = node('article','');
    const who = m.direction === 'mac_to_phone' ? 'Mac' : '网页';
    row.append(node('small', who + ' · ' + new Date(m.created_at).toLocaleString()), node('p', m.content));
    return row;
  }));
  if (!state.texts.length) $('history').append(node('p','还没有文字消息。'));
}
async function connect() {
  const code = $('code').value.trim().replace(/\s/g,'');
  try {
    const result = await api('/pair', {method:'POST',headers:{'X-Pair-Code':code}});
    $('code').value = '';
    showSession(result.token);
    await refresh();
  } catch (e) { notice(e.message); }
}
$('pair').onsubmit = e => { e.preventDefault(); connect(); };
$('logout').onclick = async () => {
  try { await api('/logout', {method:'POST'}); }
  finally { showSession(''); $('message').value = ''; }
};
$('send').onsubmit = async e => {
  e.preventDefault();
  const content = $('message').value.trim();
  if (!content) return;
  try {
    await api('/message',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({content})});
    $('message').value = '';
    await refresh();
  } catch (e) { notice(e.message); }
};
function upload(file) {
  return new Promise((resolve,reject) => {
    const xhr = new XMLHttpRequest();
    xhr.open('PUT', '/file?name=' + encodeURIComponent(file.name));
    xhr.setRequestHeader('Authorization','Bearer ' + token);
    xhr.upload.onprogress = e => { if (e.lengthComputable) $('progress').value = e.loaded / e.total * 100; };
    xhr.onerror = () => reject(Error('传输中断，请检查网络'));
    xhr.onload = () => {
      if (xhr.status === 200) return resolve();
      if (xhr.status === 401) showSession('');
      reject(Error(xhr.status === 401 ? '请重新配对' : '上传失败，请检查文件名和 Mac 可用空间'));
    };
    xhr.send(file);
  });
}
$('choose').onclick = () => $('picker').click();
$('picker').onchange = async e => {
  const files = [...e.target.files];
  busy = true;
  $('choose').disabled = $('picker').disabled = $('logout').disabled = true;
  $('progress').hidden = false;
  let sent = 0;
  try {
    for (const file of files) {
      if (file.size > 2147483648) throw Error('单个文件不能超过 2 GiB');
      $('progress').value = 0;
      await upload(file);
      sent++;
    }
    notice('已发送 ' + sent + ' 个文件');
  } catch (e) { notice('已发送 ' + sent + ' 项。' + e.message); }
  finally {
    $('picker').value = '';
    busy = $('choose').disabled = $('picker').disabled = $('logout').disabled = false;
    $('progress').hidden = true;
    refresh().catch(e => notice(e.message));
  }
};
for (const name of ['files','text']) {
  $(name + 'Tab').onclick = () => {
    $('files').hidden = name !== 'files';
    $('texts').hidden = name !== 'text';
    for (const tab of ['files','text']) $(tab + 'Tab').setAttribute('aria-pressed', String(name === tab));
  };
}
$('refresh').onclick = $('reload').onclick = () => refresh().catch(e => notice(e.message));
const pairing = new URLSearchParams(location.hash.slice(1)).get('pair');
history.replaceState(null, '', '/');
showSession(token);
if (pairing) { $('code').value = pairing; connect(); }
else $('refresh').onclick();
setInterval(() => refresh().catch(() => {}), 6000);
