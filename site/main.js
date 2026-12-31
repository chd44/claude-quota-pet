{
  const $ = id => document.getElementById(id), $$ = s => [...document.querySelectorAll(s)];
  const calm = matchMedia('(prefers-reduced-motion:reduce)');
  // 名字、台词与 App 里的 PetMood.swift 一致；后两列是拟声字和什么时候出现
  const ZH = { MOODS: {
    energetic: ['元气满满', '额度多着呢，放心用！', '冲！', '用量不到 50%', '#ffe14d', '一开始就是'],
    normal: ['状态不错', '用掉一半了，稳着点～', '嗯。', '用了 50% 以上', '#8fd3ff', '往下滑，用到 50%'],
    tired: ['有点累了', '省着点用吧，我在冒汗了…', '呼…', '用了 75% 以上', '#ff9a2e', '继续滑，用到 75%'],
    exhausted: ['快撑不住', '马上就要见底了！！', '哇啊！', '用了 90% 以上', '#ff6b60', '快滑到底，用到 90%'],
    sleeping: ['睡着了', '额度用完啦，等我睡醒 zzz', 'zzz', '额度用完', '#8d7fd0', '把这一页的额度用完'],
    revived: ['刚恢复', '满血复活！', '复活！', '额度刚重置', '#ffb0cc', '用完以后等她恢复'],
    resting: ['歇着呢', '歇着呢？额度都给你留着～', '呼～', '你歇着的时候', '#c9e8b5', '额度还多时，停 15 秒别动'],
    nervous: ['有点慌', '慢点慢点，我快跟不上了', '等等！', '用得太快', '#fff3b8', '额度还多时，猛地往下滑'],
    confused: ['有点懵', '我找不到额度数据…', '咦？', '读不到额度', '#d9d6cc', '去附录退出登录'],
    loading: ['醒过来中', '唔…还没到时间…', '嗯？', '正在读额度', '#d8ccff', '没到时间就叫醒她'],
    poke: ['被戳了', '呀！', '呀！', '点她一下', '#ffd0b0', '戳封面上的她'],
    pout: ['闹别扭', '别戳啦！', '哼！', '连着戳她', '#ff9fae', '连着戳她 5 下'],
  }, WHO: {
    claude: ['classic', 'nervous', '66%', 870, '五小时会话和每周额度', '照现在的速度会不会提前用完，她会先算好，告诉你大概几点见底。'],
    codex: ['dragon', 'energetic', '38%', 824, '重置卡也帮你记着', '除了额度，还能看重置卡剩几张、哪天到期，48 小时内到期会标橙。只看，绝不替你用掉。'],
    agy: ['prism', 'revived', '38%', 1160, '两组模型分开看', 'Gemini 和 Claude / GPT 各有各的五小时窗口和每周窗口，分开显示，不会混在一起。'],
  }, title: 'QuotaPet：住在 macOS 菜单栏的额度小宠物', comma: '，', colon: '：', used: '已用 ', shot: (w, p) => `${w} 额度面板，菜单栏显示 ${p}`,
    hello: '嗨，这一页也有额度，\n往下滑就在用哦', all: '十二种都见过了，你比我还懂我！', found: (n) => `新状态 ${n} / 12`,
    soon: s => s < 90 ? `照这样滑，约 ${s} 秒后用完` : `照这样滑，约 ${Math.round(s / 60)} 分钟后用完`, still: '你停着，额度没在动', plenty: '慢慢看，够用', unknown: '读不到，稍后自动重试', gone: '用完了，等重置',
    off: '关掉这个玩法', on: '打开这个玩法', out: '退出登录试试', back: '重新登录', term: '你也打一句，按回车', got: (n, b) => b ? `收到 ${n} 个字，用掉 ${b}%` : `收到 ${n} 个字，内容没留`, dial: ['拖动额度条，<br>用掉它试试', '这一页也有额度，<br>拖到底试试'],
    log: { open: '打开这一页', ask: n => `在第 1 话打了 ${n} 个字`, poke: n => `戳了她${n > 1 ? ` ${n} 下` : '一下'}`, pet: n => `换成「${n}」`, dry: '用完了这一页的额度', cli: '退出登录' }, unread: '没看', none: '无', nudge: '你还没打过字。<a href="#askIn">去第 1 话打一句</a>，再回来看这里。',
    bill: ['看了', '滑了', '戳了她', '见过', '合计'], time: s => s < 60 ? `${s} 秒` : `${s / 60 | 0} 分 ${s % 60} 秒`, dist: d => `${d} 米`, times: n => n ? `${n} 下` : '一下都没有', moods: n => `${n} / 12 种状态`, sum: p => `本页额度 ${p}%` };
  // 英文的状态名、台词和宠物名也取自 App 的英文界面
  const EN = { MOODS: {
    energetic: ['Energized', 'Plenty of quota left, go for it!', 'GO!', 'Under 50% used', '#ffe14d', 'She starts out this way'],
    normal: ['Doing fine', 'Half gone, pace yourself~', 'HMM.', '50% used or more', '#8fd3ff', 'Scroll until 50% is used'],
    tired: ['Tired', 'Easy there, I’m starting to sweat…', 'PHEW…', '75% used or more', '#ff9a2e', 'Keep going to 75%'],
    exhausted: ['Almost out', 'We’re about to run dry!!', 'WAAH!', '90% used or more', '#ff6b60', 'Nearly at the end, 90%'],
    sleeping: ['Asleep', 'All used up, wake me when it’s back zzz', 'zzz', 'Quota used up', '#8d7fd0', 'Use up this page’s quota'],
    revived: ['Recharged', 'Fully recharged!', 'BACK!', 'Quota just reset', '#ffb0cc', 'Let her recharge'],
    resting: ['Resting', 'Taking a break? Your quota’s safe with me~', 'AHH~', 'While you take a break', '#c9e8b5', 'Stop for 15 seconds before 75%'],
    nervous: ['Nervous', 'Slow down, I can barely keep up', 'WAIT!', 'Burning too fast', '#fff3b8', 'Scroll really fast before 75%'],
    confused: ['Confused', 'I can’t find any usage data…', 'HUH?', 'No quota to read', '#d9d6cc', 'Sign out in the Extra chapter'],
    loading: ['Waking up', 'Mm… is it time yet…', 'HUH?', 'Reading your quota', '#d8ccff', 'Wake her too early'],
    poke: ['Poked', 'Eek!', 'EEK!', 'Click her once', '#ffd0b0', 'Poke her on the cover'],
    pout: ['Pouting', 'Stop poking me!', 'HMPH!', 'Keep poking her', '#ff9fae', 'Poke her 5 times in a row'],
  }, WHO: {
    claude: ['classic', 'nervous', '66%', 870, '5-hour session and weekly quota', 'She works out whether your current pace will run dry early, and tells you roughly when.'],
    codex: ['dragon', 'energetic', '38%', 824, 'Keeps track of your resets', 'See how many Codex resets you have and when they expire, in orange within 48 hours. View only: she never uses one for you.'],
    agy: ['prism', 'revived', '38%', 1160, 'Two model groups, kept apart', 'Gemini and Claude / GPT each have their own 5-hour and weekly limits, so each gets its own bars.'],
  }, title: 'QuotaPet: a quota pet for your Mac menu bar', comma: ', ', colon: ': ', used: 'Used ', shot: (w, p) => `${w} quota panel, menu bar shows ${p}`,
    hello: 'Hi! This page has a quota too.\nScrolling uses it up', all: 'All twelve! You know me better than I do', found: n => `New mood ${n} / 12`,
    soon: s => s < 90 ? `At this rate, gone in about ${s} sec` : `At this rate, gone in about ${Math.round(s / 60)} min`, still: 'You’ve stopped, so it’s not moving', plenty: 'Take your time, there’s enough', unknown: 'Can’t read it, retrying shortly', gone: 'All used, waiting for the reset',
    off: 'Turn this off', on: 'Turn this on', out: 'Try signing out', back: 'Sign back in', term: 'Type one yourself, then Enter', got: (n, b) => b ? `Got ${n} characters, ${b}% used` : `Got ${n} characters, kept none`, dial: ['Drag the bar <br>and burn some quota', 'This page has a quota.<br>Drag it all the way'],
    log: { open: 'Opened this page', ask: n => `Typed ${n} characters in Chapter 1`, poke: n => n > 1 ? `Poked her ${n} times` : 'Poked her', pet: n => `Switched to ${n}`, dry: 'Used up this page’s quota', cli: 'Signed out' }, unread: 'not read', none: 'none', nudge: 'You haven’t typed anything yet. <a href="#askIn">Type a line in Chapter 1</a>, then come back.',
    bill: ['Read for', 'Scrolled', 'Poked her', 'Met', 'Total'], time: s => s < 60 ? `${s} sec` : `${s / 60 | 0} min ${s % 60} sec`, dist: d => `${d} m`, times: n => n ? n === 1 ? 'once' : `${n} times` : 'not once', moods: n => `${n} / 12 moods`, sum: p => `Page quota ${p}%` };
  const CAST = [
    ['classic', '经典', 'Claude', '#ffd9b8', 'Classic'], ['neko', '猫耳', 'Claude', '#c9b8ff', 'Cat ears'], ['youth', '青春', 'Claude', '#ff8f8f', 'Youthful'],
    ['witch', '魔女', 'Claude', '#ffc24d', 'Witch'], ['shades', '墨镜', 'Claude', '#8fd3ff', 'Shades'],
    ['dragon', '龙娘', 'Codex', '#a9c4ff', 'Dragon girl'], ['hanfu', '汉服', 'Codex', '#ffc4d4', 'Hanfu'], ['geek', '极客', 'Codex', '#b7ff9e', 'Geek'],
    ['prism', '棱镜礼装', 'agy', '#ffe14d', 'Prism Regalia'], ['pilot', '反重力飞行员', 'agy', '#7fd6e8', 'Zero-G Pilot'], ['gardener', '绣球花匠', 'agy', '#cfe89a', 'Hydrangea Gardener'],
  ];
  // 语言：先看上次选的，没有就跟浏览器
  let saved = null; try { saved = localStorage.getItem('lang'); } catch {}
  let en = saved ? saved === 'en' : !/^zh/i.test(navigator.language || 'zh');
  let { MOODS, WHO, ...T } = en ? EN : ZH;
  const nameOf = p => CAST.find(c => c[0] === p)[en ? 4 : 1];
  const moodOf = p => p < 50 ? 'energetic' : p < 75 ? 'normal' : p < 90 ? 'tired' : p < 100 ? 'exhausted' : 'sleeping';
  const src = (p, m) => `pets/${p}/${m}.webp`;
  const sm = (p, m) => `pets/${p}/s/${m}.webp`; // 小图位用的小图
  const wait = ms => new Promise(r => setTimeout(r, ms));
  const txt = (el, s) => { if (el.textContent !== String(s)) el.textContent = s; };
  // 备好的图都留着引用：点的时候直接换，不用再等下载
  const bank = new Map(), queue = []; let busy = 0;
  const load = (url, low) => {
    let i = bank.get(url);
    if (!i) { i = new Image(); if (low) i.fetchPriority = 'low'; i.src = url; bank.set(url, i); }
    return i;
  };
  const ready = url => load(url).decode().catch(() => {});
  // 换图：新图解码好了再换上去，中间不会空一下
  const setSrc = (img, s) => {
    if ((img.want || img.getAttribute('src')) === s) return;
    img.want = s;
    if (!img.getAttribute('src')) { img.src = s; return; }
    ready(s).then(() => { if (img.want === s) img.src = s; });
  };
  const pump = () => { while (busy < 4 && queue.length) {
    const i = load(queue.shift(), true); if (i.complete) continue;
    const next = () => { busy--; pump(); };
    busy++; i.addEventListener('load', next, { once: true }); i.addEventListener('error', next, { once: true });
  } };
  const warm = urls => { queue.push(...urls.filter(u => !bank.has(u))); pump(); };
  // 看不见的地方等画面先动了再更新
  const later = fn => requestAnimationFrame(() => setTimeout(fn));
  const play = (el, frames, ms, easing = 'cubic-bezier(.2,1.5,.4,1)') => { if (!calm.matches) el.animate(frames, { duration: ms, easing }); };
  // 只写起点，终点就是它平时的样子，不用当场去量
  const pop = el => play(el, [{ scale: .3, rotate: '-15deg', opacity: 0, offset: 0 }], 340);

  const cover = $('top'), range = $('quota'), root = document.documentElement;
  let pet = 'classic', used = 42, override = null, timer = 0, pokes = 0, last = 'energetic', coverSeen = true;

  // ---- 这一页自己的额度：滑动、打字、戳她都会用掉。全在浏览器里，只为好玩 ----
  let playing = true; try { playing = localStorage.getItem('play') !== 'off'; } catch {}
  const seen = new Set(['energetic']), burns = [], log = [];
  const born = Date.now(); let gone = 0, pokeSum = 0, trend = null, trendTimer = 0, idleTimer = 0, dried = false, dries = 0;
  const max = () => root.scrollHeight - innerHeight;
  const calmBand = () => ['energetic', 'normal'].includes(moodOf(used));
  const mood = () => override || (trend === 'confused' ? trend : trend && calmBand() ? trend : moodOf(used));
  const shown = () => mood() === 'confused' ? '?' : Math.floor(used) + '%';
  let drawing = 0;
  function burn(n, dry) {
    if (!playing || $('iris').open) return;
    const top = dry ? 100 : 99, was = used; if (used >= top) return;
    used = Math.min(top, used + n);
    burns.push([performance.now(), used - was]);
    range.value = used;
    if (!drawing) drawing = requestAnimationFrame(() => { drawing = 0; refresh(); });
  }
  // 按最近 8 秒的速度估还剩多久，和 App 里「照这个速度几点用完」一个意思
  function pace() {
    const now = performance.now(); while (burns.length && now - burns[0][0] > 8000) burns.shift();
    if (mood() === 'confused') return T.unknown; if (used >= 100) return T.gone;
    const v = burns.reduce((s, b) => s + b[1], 0) / 8; if (v < .05) return T.still;
    const left = Math.ceil((100 - used) / v / 5) * 5; return left > 600 ? T.plenty : T.soon(left);
  }
  function setTrend(t, ms) {
    clearTimeout(trendTimer); trend = t; refresh();
    if (t && ms) trendTimer = setTimeout(() => { trend = null; refresh(); }, ms);
  }

  function drawCover() {
    const m = mood(), pct = Math.floor(used);
    cover.dataset.mood = m;
    range.style.setProperty('--p', used);
    txt($('num'), m === 'confused' ? '?' : pct);
    setSrc($('petImg'), src(pet, m));
    $('petImg').alt = nameOf(pet) + T.comma + MOODS[m][0];
    // 旁边两格是另外两家的宠物，跟着一起反应
    const side = ['dragon', 'prism', 'classic'].filter(p => p !== pet);
    setSrc($('eye1'), src(side[0], m)); setSrc($('eye2'), src(side[1], m));
    $$('.eye .tag').forEach((t, i) => txt(t, CAST.find(c => c[0] === side[i])[2]));
    // 菜单栏和小面板的示意，跟封面用同一个数
    setSrc($('liveTray'), sm(pet, m)); setSrc($('livePet'), sm(pet, m));
    txt($('liveNum'), shown()); txt($('liveBig'), shown());
    txt($('liveWho'), CAST.find(c => c[0] === pet)[2]);
    txt($('liveMood'), MOODS[m][0]);
    $('liveBar').style.transform = `scaleX(${used / 100})`;
    range.setAttribute('aria-valuetext', T.used + pct + '%' + T.comma + MOODS[m][0]);
    if (m !== last) {
      last = m;
      $('say').textContent = MOODS[m][1];
      $('sfx').textContent = MOODS[m][2];
      pop($('sfx')); pop($('say'));
      play($('petImg'), [{ transform: 'translateY(3%) scale(.97)' }, { transform: 'none' }], 300);
    }
  }
  // 右上角的她，和点开的小面板
  function drawTray() {
    const m = mood();
    txt($('trayNum'), shown());
    setSrc($('trayPet'), sm(pet, m));
    $('tray').dataset.mood = m;
    if ($('mini').hidden) return;
    $('mini').dataset.mood = m;
    setSrc($('miniPet'), sm(pet, m));
    $('miniMood').textContent = MOODS[m][0]; $('miniSay').textContent = MOODS[m][1];
    $('miniNum').textContent = shown(); $('miniBar').style.transform = `scaleX(${used / 100})`;
    $('miniRate').textContent = pace(); $('miniSeen').textContent = seen.size + ' / 12';
  }
  let was = 'energetic';
  function refresh() {
    if (coverSeen) drawCover();
    drawTray();
    const m = mood(); if (m !== was) { was = m; meet(m); }
  }
  function flash(m, ms) {
    clearTimeout(timer); override = m; refresh();
    timer = setTimeout(() => { override = null; pokes = 0; refresh(); }, ms);
  }

  // 她从菜单栏倒挂下来说一句
  let peekTimer = 0, peekAt = -1e9;
  function peek(say, m, stamp) {
    if (!playing || !$('mini').hidden || $('iris').open || performance.now() - peekAt < 3200) return;
    peekAt = performance.now();
    clearTimeout(peekTimer);
    ready(sm(pet, m)).then(() => {
      if (!$('mini').hidden || $('iris').open) return;
      $('peekPet').src = sm(pet, m); $('peekSay').textContent = say;
      if (stamp) { const s = document.createElement('small'); s.textContent = stamp; $('peekSay').append(s); }
      $('peek').classList.add('on');
      peekTimer = setTimeout(() => $('peek').classList.remove('on'), 3400);
    });
  }
  // 第一次见到某个状态：图鉴翻开一格
  function meet(m) {
    if (seen.has(m) || !playing) return;
    seen.add(m); later(() => drawAlbum(m));
    // 封面上看得到她时不用再探头
    if (!coverSeen || m === 'resting') peek(seen.size === 12 ? T.all : MOODS[m][1], m, T.found(seen.size));
  }

  // 额度见底：黑幕收到她脸上，倒数，再满血复活。
  // 会动的只有 transform 和 opacity，画面不用逐帧重画
  const iris = $('iris'), lid = iris.querySelector('.lid'), sunny = iris.querySelector('.sunny');
  let irisTick = 0, irisLeft = 0, hurry = false;
  const rowPets = () => $$('#row img');
  const awakeSrc = i => i.getAttribute('src').replace('sleeping', 'revived');
  const move = (el, frames, ms, easing) => calm.matches ? Promise.resolve() : el.animate(frames, { duration: ms, easing, fill: 'both' }).finished.catch(() => {});
  // 以 (x, y) 为圆心、r 为半径摆好一个圆
  const circle = (el, x, y, r) => Object.assign(el.style, { left: x - r + 'px', top: y - r + 'px', width: r * 2 + 'px', height: r * 2 + 'px' });
  async function runDry(el) {
    if (!playing || iris.open) return;
    signIn(); used = 100; range.value = 100; trend = null; override = null; refresh(); note('dry');
    const b = el.getBoundingClientRect(), r = Math.min(innerWidth, innerHeight) * .16;
    const x = Math.min(innerWidth - 40, Math.max(40, b.left + b.width * .5)), y = Math.min(innerHeight - 40, Math.max(96, b.top + b.height * .45));
    setSrc($('irisPet'), src(pet, 'sleeping')); $('irisSfx').textContent = 'zzz';
    iris.className = 'iris'; $('mini').hidden = true; $('tray').setAttribute('aria-expanded', false); $('peek').classList.remove('on');
    [lid, sunny, iris].forEach(n => n.getAnimations().forEach(a => a.cancel()));
    circle(lid, x, y, r);
    hurry = false; iris.showModal(); root.classList.add('dry');
    // 趁黑着，把醒来要用的图先解码好
    ready(src(pet, 'loading')); ready(src(pet, 'revived')); rowPets().forEach(i => ready(awakeSrc(i)));
    await move(lid, [{ transform: `scale(${Math.hypot(innerWidth, innerHeight) / r})` }, { transform: 'scale(1)' }], 820, 'cubic-bezier(.6,0,.2,1)');
    if (!calm.matches && !hurry) await wait(380);
    if (!iris.open) return;
    iris.classList.add('shut'); $('irisWake').focus({ preventScroll: true });
    irisLeft = 10; $('irisNum').textContent = '0:10';
    irisTick = setInterval(() => { $('irisNum').textContent = '0:' + String(--irisLeft).padStart(2, '0'); if (irisLeft <= 0) wake(); }, 1000);
    if (hurry) wake(true);
  }
  async function wake(early) {
    if (!iris.classList.contains('shut') || iris.classList.contains('up')) return;
    clearInterval(irisTick); iris.classList.add('up');
    if (early) { // 没到时间就叫：先迷糊一下
      override = 'loading'; meet('loading'); setSrc($('irisPet'), src(pet, 'loading')); $('irisSfx').textContent = MOODS.loading[2]; pop($('irisSfx'));
      await Promise.all([wait(520), ready(src(pet, 'revived'))]);
    }
    if (!iris.open) return;
    // 太阳从她背后炸开，铺满以后才动底下的页面
    const h = iris.querySelector('.hole').getBoundingClientRect(), x = h.left + h.width / 2, y = h.top + h.height / 2;
    const R = Math.ceil(Math.hypot(Math.max(x, innerWidth - x), Math.max(y, innerHeight - y))) + 8;
    circle(sunny, x, y, R);
    setSrc($('irisPet'), src(pet, 'revived')); $('irisSfx').textContent = MOODS.revived[2]; iris.classList.add('sun'); pop($('irisSfx'));
    await move(sunny, [{ transform: `scale(${h.width / 2 / R}) rotate(-14deg)` }, { transform: 'scale(1) rotate(0deg)' }], 460, 'cubic-bezier(.2,.8,.3,1)');
    if (!iris.open) return;
    refill();
    await wait(480);
    await move(iris, [{ opacity: 1, transform: 'scale(1)' }, { opacity: 0, transform: 'scale(1.18)' }], 300, 'ease-in');
    if (iris.open) iris.close();
  }
  function refill() {
    dries++; used = 0; range.value = 0; burns.length = 0; pokes = 0; override = 'revived'; refresh();
    rowPets().forEach(i => { i.src = awakeSrc(i); });
    root.classList.remove('dry');
  }
  // 正常醒来和被系统直接关掉（比如连按 Esc、手机返回键）都走这里收尾
  iris.addEventListener('close', () => { clearInterval(irisTick); if (root.classList.contains('dry')) refill(); flash('revived', 2600); });
  const rouse = () => { if (iris.classList.contains('shut')) wake(true); else hurry = true; };
  iris.addEventListener('keydown', e => { if (e.key === 'Escape') { e.preventDefault(); rouse(); } });
  iris.addEventListener('cancel', e => { e.preventDefault(); rouse(); });
  $('irisWake').addEventListener('click', () => wake(true));

  // 滑动用额度；滑太猛她会慌，停久了她就歇着
  let lastY = scrollY, trail = [], restTimer = 0, jumping = false, jumpTimer = 0;
  // 点链接、按后退时页面自己滚过去，不是人在滑，不算额度
  const jump = ms => { jumping = true; clearTimeout(jumpTimer); jumpTimer = setTimeout(() => { jumping = false; }, ms); };
  addEventListener('click', e => { if (e.target.closest?.('a[href^="#"]')) jump(500); }, true);
  addEventListener('popstate', () => jump(500));
  ['wheel', 'touchmove'].forEach(t => addEventListener(t, () => { jumping = false; }, { passive: true }));
  addEventListener('scroll', () => {
    const y = scrollY, d = Math.abs(y - lastY), now = performance.now(); lastY = y;
    if (!d || now < 700 || $('iris').open) return; // 刷新后浏览器自己恢复位置的那一下不算
    if (jumping) return jump(200);
    gone += d; burn(d / Math.max(1, max()) * 58);
    trail.push([now, d]); trail = trail.filter(t => now - t[0] < 700);
    if (trail.reduce((s, t) => s + t[1], 0) > innerHeight * 3.2 && trend !== 'confused') setTrend('nervous', 2600);
    clearTimeout(restTimer); restTimer = setTimeout(() => {
      // 第一次翻到最后一页，正好用完
      if (!dried && used >= 90 && max() - scrollY < 60) { dried = true; runDry($('row').children[3]); }
    }, 900);
  }, { passive: true });
  function awake() {
    if (trend === 'resting') setTrend(null);
    clearTimeout(idleTimer); idleTimer = setTimeout(() => { if (!document.hidden && !trend && !override && !$('iris').open && playing) setTrend('resting'); }, 15000);
  }
  ['scroll', 'pointermove', 'pointerdown', 'keydown'].forEach(t => addEventListener(t, awake, { passive: true })); awake();
  setInterval(() => { if (!$('mini').hidden) drawTray(); if (finSeen) drawBill(); }, 1000);

  range.addEventListener('input', () => { signIn(); clearTimeout(timer); override = null; used = +range.value; refresh(); });
  range.addEventListener('change', () => { if (used >= 100) runDry($('petImg')); });
  const reset = () => { signIn(); used = 0; range.value = 0; flash('revived', 2800); };
  $('reset').addEventListener('click', reset);
  $('wake').addEventListener('click', reset);
  $('pet').addEventListener('click', () => {
    pokes++; pokeSum++; note('poke');
    const m = moodOf(used);
    if (m === 'sleeping') return flash('loading', 1300);
    flash(pokes > 4 && calmBand() ? 'pout' : 'poke', 1300);
  });

  // 小面板
  const toggle = open => { $('mini').hidden = !open; $('tray').setAttribute('aria-expanded', open); if (open) { $('peek').classList.remove('on'); drawTray(); } };
  $('tray').addEventListener('click', () => toggle($('mini').hidden));
  $('mini').addEventListener('click', e => { if (e.target.closest('a')) toggle(false); });
  addEventListener('pointerdown', e => { if (!$('mini').hidden && !e.target.closest('#mini,#tray')) toggle(false); });
  addEventListener('keydown', e => { if (e.key === 'Escape' && !$('mini').hidden) { toggle(false); $('tray').focus(); } });
  $('play').addEventListener('click', () => {
    playing = !playing; try { localStorage.setItem('play', playing ? 'on' : 'off'); } catch {}
    if (!playing) { signIn(); setTrend(null); }
    drawPlay(); drawAlbum();
  });

  function drawPlay() { $('play').textContent = playing ? T.off : T.on; $('dial').innerHTML = T.dial[+playing]; $('askIn').placeholder = T.term; }

  // 她的记录：时间、做了什么。打字只记字数，内容当场就丢
  function note(k, v) {
    const top = log[0];
    if (k === 'poke' && top && top.k === k) { top.v++; top.at = new Date(); } else log.unshift({ k, v: k === 'poke' ? 1 : v, at: new Date() });
    log.length = Math.min(log.length, 40); later(drawLog);
  }
  function drawLog() {
    const asked = log.some(l => l.k === 'ask');
    const rows = log.slice(0, 5); if (asked && !rows.some(l => l.k === 'ask')) rows[4] = log.find(l => l.k === 'ask');
    $('logRows').innerHTML = rows.map(l => {
      const w = T.log[l.k], what = typeof w === 'function' ? w(l.k === 'pet' ? nameOf(l.v) : l.v) : w;
      const c = l.k === 'ask' ? `<span class="bar-out" style="--n:${Math.min(l.v, 16)}"></span>${T.unread}` : T.none;
      return `<tr><td>${l.at.toTimeString().slice(0, 8)}</td><td>${what}</td><td>${c}</td></tr>`;
    }).join('') + (asked ? '' : `<tr class="nudge"><td colspan="3">${T.nudge}</td></tr>`);
  }
  $('ask').addEventListener('submit', e => {
    e.preventDefault();
    const n = [...$('askIn').value.trim()].length; $('askIn').value = '';
    if (!n) return;
    const b = Math.min(15, 4 + Math.round(n / 3));
    note('ask', n); $('askIn').placeholder = T.got(n, playing && b); pop($('ask').closest('.pn').querySelector('.sfx'));
    if (used + b >= 100) return runDry($('trayPet'));
    burn(b);
  });

  // 附录：退出登录，她就读不到额度了；过一会儿自己重新检测
  function drawCli() { const out = trend === 'confused'; $('cli').textContent = out ? T.back : T.out; $('term3').classList.toggle('out', out); }
  let cliTimer = 0;
  function signIn() { clearTimeout(cliTimer); if (trend !== 'confused') return false; trend = null; drawCli(); return true; }
  const login = () => { if (signIn()) flash('loading', 1300); };
  $('cli').addEventListener('click', () => {
    if (trend === 'confused') return login();
    note('cli'); setTrend('confused'); drawCli(); cliTimer = setTimeout(login, 9000);
  });

  // 最后一页的账单
  let finSeen = false;
  function drawBill() {
    const v = [T.time(Math.round((Date.now() - born) / 1000)), T.dist((gone / 96 * .0254).toFixed(1)), T.times(pokeSum), T.moods(seen.size), T.sum(dries * 100 + Math.floor(used))];
    $('bill').innerHTML = T.bill.map((k, i) => `<div><dt>${k}</dt><dd>${v[i]}</dd></div>`).join('');
  }

  // 第 2 话
  async function drawWho(who, first) {
    const [p, m, pct, h, t, d] = WHO[who], lang = en;
    $('three').dataset.who = who;
    $$('.tabs button').forEach(b => b.setAttribute('aria-pressed', b.dataset.who === who));
    const shot = `img/panel-${who}${en ? '-en' : ''}.webp`;
    if (!first) { await Promise.all([src(p, m), sm(p, m), shot].map(ready)); if ($('three').dataset.who !== who || lang !== en) return; } // 等图时换了页签或语言，这次作废
    $('whoPet').src = src(p, m); $('whoPet').alt = nameOf(p);
    $('whoTray').src = sm(p, m); $('whoPct').textContent = pct;
    $('whoShot').height = h; $('whoShot').src = shot;
    $('whoShot').alt = T.shot({ claude: 'Claude', codex: 'Codex', agy: 'agy' }[who], pct);
    $('whoT').textContent = t; $('whoP').textContent = d;
    if (!first) {
      play($('whoPet'), [{ transform: 'translateX(-14%)', opacity: 0 }, { transform: 'none', opacity: 1 }], 320);
      play($('whoShot'), [{ translate: '0 8%', rotate: '5deg', opacity: 0, offset: 0 }], 380);
      pop($('cut'));
    }
  }
  $$('.tabs button').forEach(b => b.addEventListener('click', () => drawWho(b.dataset.who)));

  // 登场人物
  const build = () => {
  $('wall').innerHTML = CAST.map(([p, , w, c]) => [p, nameOf(p), w, c]).map(([p, n, w, c]) =>
    `<button type="button" data-pet="${p}" style="--c:${c}"><span class="cut"><img src="${src(p, 'normal')}" loading="lazy" width="1000" height="1000" alt=""></span><span class="nm"><small>${w}</small>${n}</span></button>`).join('');
  $('moods').innerHTML = Object.entries(MOODS).map(([m, v]) =>
    `<li style="--c:${v[4]}"><span><img data-mood="${m}" loading="lazy" width="1000" height="1000" alt=""></span><b></b><small></small></li>`).join('');
  };
  function drawAlbum(fresh) {
    $('bill').hidden = !playing;
    $$('#moods li').forEach(li => {
      const i = li.querySelector('img'), m = i.dataset.mood, on = !playing || seen.has(m), v = MOODS[m];
      li.classList.toggle('lock', !on);
      li.querySelector('b').textContent = on ? v[0] : '？？？'; li.querySelector('small').textContent = on ? v[3] : v[5];
      i.alt = on ? nameOf(pet) + T.colon + v[0] : '';
      if (m === fresh) play(li.firstChild, [{ transform: 'rotateY(90deg)' }, { transform: 'none' }], 420);
    });
    $('seenNum').textContent = (playing ? seen.size : 12) + ' / 12';
    $('showAll').hidden = !playing || seen.size === 12;
  }
  $('showAll').addEventListener('click', () => { Object.keys(MOODS).forEach(m => seen.add(m)); drawAlbum(); drawTray(); });
  function drawCast(keep) {
    $$('#wall button').forEach(b => {
      const on = b.dataset.pet === pet;
      b.setAttribute('aria-pressed', on);
      setSrc(b.querySelector('img'), src(b.dataset.pet, on ? 'revived' : 'normal'));
      const c = CAST.find(c => c[0] === b.dataset.pet); b.querySelector('.nm').lastChild.data = nameOf(c[0]);
    });
    $('castName').textContent = nameOf(pet);
    if (!keep) $$('#moods img').forEach(i => setSrc(i, sm(pet, i.dataset.mood)));
    drawAlbum();
  }
  $('wall').addEventListener('click', e => {
    const b = e.target.closest('button');
    if (!b) return;
    if (pet !== b.dataset.pet) note('pet', b.dataset.pet);
    pet = b.dataset.pet; drawCast(true); if (coverSeen) drawCover(); drawTray();
    // 十二张一起备好再翻，最多等 0.7 秒
    const p = pet, tiles = $$('#moods img'); queue.length = 0; // 先让这一位的图走
    Promise.race([Promise.all(tiles.map(i => ready(sm(p, i.dataset.mood)))), wait(700)]).then(() => {
      if (pet !== p) return;
      tiles.forEach((i, n) => {
        setSrc(i, sm(p, i.dataset.mood));
        if (!calm.matches) i.closest('span').animate([{ transform: 'scale(.8)', opacity: 0 }, { transform: 'none', opacity: 1 }], { duration: 260, delay: n * 22, easing: 'cubic-bezier(.2,1.4,.4,1)', fill: 'backwards' });
      });
      warm([p, 'dragon', 'prism'].flatMap(big));
    });
  });

  $('row').innerHTML = ['witch', 'geek', 'dragon', 'classic', 'prism', 'hanfu', 'neko'].map(p => `<img src="${src(p, 'sleeping')}" loading="lazy" width="1000" height="1000" alt="">`).join('');

  // 分镜进屏时盖上来，只播一次
  if (!calm.matches && 'IntersectionObserver' in window) {
    const seen = new IntersectionObserver(es => es.forEach(e => {
      if (!e.isIntersecting) return;
      seen.unobserve(e.target);
      e.target.animate([{ transform: 'translateY(46px) scale(.94)', opacity: 0 }, { transform: 'none', opacity: 1 }], { duration: 420, easing: 'cubic-bezier(.2,1.25,.4,1)' });
      const s = e.target.querySelector('.sfx'); if (s) pop(s);
    }), { threshold: .12 });
    $$('.page .pn,.steps .pn,.shy').forEach(el => seen.observe(el));
  }
  if ('IntersectionObserver' in window) {
    new IntersectionObserver(([e]) => { coverSeen = e.isIntersecting; if (coverSeen) drawCover(); }, { rootMargin: '-90px 0px' }).observe(cover);
    new IntersectionObserver(([e]) => { finSeen = e.isIntersecting; if (finSeen) drawBill(); }).observe($('bill'));
  }
  addEventListener('load', () => setTimeout(() => peek(T.hello, mood()), 1100));
  // 页面开好以后，趁闲着把点一下就会用到的图先取回来；手机和省流量模式先只取小图，碰到封面再取大图
  const FACES = ['poke', 'revived', 'normal', 'tired', 'exhausted', 'sleeping', 'pout', 'loading', 'confused', 'nervous', 'resting', 'energetic'];
  const small = p => FACES.map(m => sm(p, m)), big = p => FACES.map(m => src(p, m));
  const thrift = navigator.connection?.saveData || matchMedia('(max-width:640px)').matches;
  addEventListener('load', () => {
    warm([src(pet, 'poke'), src(pet, 'revived'), ...small(pet)]);
    if (!thrift) warm([pet, 'dragon', 'prism'].flatMap(big));
  });
  if (thrift) ['pointerover', 'focusin'].forEach(t => cover.addEventListener(t, () => warm([pet, 'dragon', 'prism'].flatMap(big)), { once: true }));
  const near = (el, urls) => {
    if (!('IntersectionObserver' in window)) return;
    const o = new IntersectionObserver(([e]) => { if (e.isIntersecting) { o.disconnect(); warm(urls()); } }, { rootMargin: '900px 0px' }); o.observe(el);
  };
  near($('three'), () => Object.entries(WHO).flatMap(([w, [p, m]]) => [src(p, m), sm(p, m), `img/panel-${w}${en ? '-en' : ''}.webp`]));
  near($('wall'), () => CAST.map(c => src(c[0], 'revived')));
  // 鼠标移到或手指按到哪位，就先取哪位的表情
  ['pointerover', 'pointerdown', 'focusin'].forEach(t => $('wall').addEventListener(t, e => { const b = e.target.closest('button'); if (b) [src(b.dataset.pet, 'revived'), ...small(b.dataset.pet)].forEach(u => load(u)); }));

  // 实机演示：滚到才放，滚走就停；开了减弱动态效果时等人点播放
  let filmSeen = false, filmHeld = false;
  $('film').addEventListener('pause', () => { if (filmSeen && !$('film').ended) filmHeld = true; });
  $('film').addEventListener('play', () => { filmHeld = false; });
  if ('IntersectionObserver' in window) new IntersectionObserver(([e]) => {
    filmSeen = e.isIntersecting;
    if (!filmSeen) $('film').pause(); else if (!calm.matches && !filmHeld) $('film').play().catch(() => {});
  }, { threshold: .35 }).observe($('film'));

  // 换语言：英文写在 data-en 里，中文是原文
  const orig = new Map();
  const ATTR = [['data-en', null], ['data-en-label', 'aria-label'], ['data-en-alt', 'alt']];
  function setLang(next) {
    en = next; ({ MOODS, WHO, ...T } = en ? EN : ZH);
    document.documentElement.lang = en ? 'en' : 'zh-CN';
    document.title = T.title;
    ATTR.forEach(([a, to]) => $$(`[${a}]`).forEach(el => {
      const k = a + (el.dataset.k ||= orig.size + 1);
      if (!orig.has(k)) orig.set(k, to ? el.getAttribute(to) : el.innerHTML);
      const v = en ? el.getAttribute(a) : orig.get(k);
      if (to) el.setAttribute(to, v); else el.innerHTML = v;
    }));
    const film = $('film'), clip = en ? film.dataset.srcEn : film.dataset.src;
    if (film.getAttribute('src') !== clip) { film.poster = clip.replace('.mp4', '.webp'); film.src = clip; if (filmSeen && !calm.matches && !filmHeld) film.play().catch(() => {}); }
    const b = $('lang'); b.textContent = en ? '中文' : 'EN'; b.lang = en ? 'zh-CN' : 'en'; b.setAttribute('aria-label', en ? '中文：切换到中文' : 'EN: switch to English');
    if (!$('wall').firstChild) build();
    drawCast(); drawWho($('three').dataset.who, true); last = ''; drawCover(); drawTray(); drawLog(); drawCli(); drawBill();
    drawPlay();
  }
  $('lang').addEventListener('click', () => { setLang(!en); try { localStorage.setItem('lang', en ? 'en' : 'zh'); } catch {} });
  note('open'); setLang(en);
}
