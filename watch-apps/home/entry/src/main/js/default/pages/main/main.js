import bridge from '../../common/bridge.js';

// The phone decides what is on each screen (HomeCatalog.swift); this page only draws it and sends back what was tapped.
// Kinds of screen: "list", "dial" (a value with - and +), "pad" (a remote), "keys" (large keys) and "wheel" (colours).
var OFFLINE = 'Telefonda HuaSideload açık ve saate bağlı mı?';
var STILL = 0;
var TOGGLE = 1;
var RUN = 2;
var OPEN = 3;
var BOTH = 4;
var TILE = 5;
var DOTS = {
    isik: '#E0A100', isitma: '#E2572B', mod: '#8A5CF0', proj: '#C2622D', perde: '#2A9D8F', tv: '#2F7BF6',
    kumanda: '#D6457F', cihaz: '#3E9B4F', oto: '#1F93B8', ayar: '#69727F',
    film: '#8A5CF0', up: '#2A9D8F', down: '#2A9D8F', guc: '#B93A3A', gece: '#3D55C9', gun: '#E0A100'
};
var WIDTHS = { ',': '16px', ':': '16px', '-': '26px', '%': '50px' };
var FILES = { ',': 'comma', ':': 'colon', '-': 'dash', '%': 'percent', '°': 'degree' };

// Background and text of a large key
var LOOKS = {
    go: ['#2E9E57', '#FFFFFF'], end: ['#B93A3A', '#FFFFFF'], main: ['#2F7BF6', '#FFFFFF'], up: ['#2A9D8F', '#FFFFFF'], down: ['#2A9D8F', '#FFFFFF'],
    stop: ['#4A515C', '#FFFFFF'], w: ['#F2F2F2', '#000000'], r: ['#D93636', '#FFFFFF'], g: ['#2E9E57', '#FFFFFF'], b: ['#2F5FE0', '#FFFFFF'],
    y: ['#F2C230', '#000000']
};

var timer = null;
var path = [''];      // screens from the main menu to the current one
var parts = [];
var rows = [];
var buttons = [];
var device = '';
var shown = '';
var kept = {};        // what each screen showed last, so that it appears at once the next time
var order = [];
var KEEP = 12;
var tapped = 0;
var waiting = 0;      // when the last tap was sent; answers to older questions would undo what it shows

var flash = -1;       // the shortcut or row just sent, green until the phone answers
var turned = 0;       // when the crown moved last; until it rests the phone's older values are left out
var goal = null;      // the value to send once the crown slows down
var sender = null;
var paints = null;    // the colours of the wheel on screen
var STORE = 'internal://app/menu.txt';
var stored = '';      // the main menu as it is kept on the watch, for the next start
var stale = false;    // the menu on screen comes from there and the phone has not answered yet
var answered = false;
var drawn = '';       // the rows on screen, so that they are not drawn again when only the title changed
var place = null;     // the screen these rows belong to
var FIRST = 4;        // rows that fill the display; the others follow a moment later
var drawing = 0;
var began = 0;        // how long the start takes, step by step, for the log of the phone
var steps = '';
var opened = 0;       // when the screen now waited for was opened

// Files of this app on the watch; a watch without them starts with "Yükleniyor..." as before
function file(name, options) {
    try {
        requireModule('@system.file')[name](options);
    } catch (e) {}
}

// Short vibration, so that a tap is felt without waiting for the device
function buzz() {
    try {
        requireModule('@system.vibrator').vibrate({ mode: 'short' });
    } catch (e) {}
}

// Dark drawing on a light colour
function bright(color) {
    return parseInt(color.substring(1, 3), 16) * 0.3 + parseInt(color.substring(3, 5), 16) * 0.59 + parseInt(color.substring(5, 7), 16) * 0.11 > 150;
}

function now() {
    return new Date().getTime();
}

function picture(name) {
    return '/common/images/' + name + '.png';
}

export default {
    data: {
        isList: false,
        isDial: false,
        isPad: false,
        isKeys: false,
        isWheel: false,
        ring: [],
        core: [],
        chosen: '#3A414C',
        haloBig: false,
        haloSmall: false,
        haloX: '0px',
        haloY: '0px',
        vivid: false,
        plain: true,
        dabs: [],
        turn: 0,
        powerColor: '#2B3038',
        keys0: [],
        keys1: [],
        keys2: [],
        titleColor: '#FFFFFF',
        isNote: true,
        failed: false,
        stuck: false,
        note: 'Yükleniyor...',
        title: 'Ev',
        under: '',
        hasUnder: false,
        deep: false,
        items: [],
        share: 0,
        ringColor: '#69727F',
        digits: [],
        chips: [],
        menuText: 'Menü',
        kback: false,
        kmenu: false,
        kok: false,
        kvol: false,
        kpower: false
    },
    onInit() {
        var that = this;
        path = [''];
        shown = '';
        kept = {};
        order = [];
        bridge.listen(function (message) {
            if (message.t === 'home') {
                that.receive(message);
            }
        });
        began = now();
        steps = '';
        opened = 0;
        drawn = '';
        place = null;
        bridge.start(function (problem) {
            that.step(problem ? 'X' : 'B');
        });
        this.recall();
        this.ask('');
        this.retry(2);
        timer = setInterval(function () {
            // A remote shows nothing that could change
            if (!that.isPad && !that.isKeys && !that.isWheel && now() - waiting > 3000) {
                that.ask('');
            }
        }, 7000);
    },
    step(name) {
        steps += name + (now() - began) + ' ';
    },
    // B connected, O menu read, C drawn, A answer, G answer drawn, in ms. Goes to the log only; nothing waits for it
    report(text) {
        bridge.send({ t: 'home', d: text });
    },
    // The main menu of the last time appears at once; the phone's answer corrects it
    recall() {
        var that = this;
        stored = '';
        stale = false;
        answered = false;
        file('readText', {
            uri: STORE,
            success: function (data) {
                var message = null;
                try {
                    message = JSON.parse(data.text);
                } catch (e) {}
                if (answered || path.length > 1 || that.failed || !message || message.k !== 'list' || !message.i || !message.i.length) {
                    return;
                }
                stored = data.text;
                that.step('O');
                that.draw(message);
                that.step('C');
                stale = true;
                that.under = 'Güncelleniyor...';
                that.hasUnder = true;
            },
            fail: function () {
                that.step('-');
            }
        });
    },
    store(message) {
        // The watch reads at most 4 KB at once, and a Turkish letter takes two bytes: a longer menu keeps its first rows
        var some = message.i;
        var text = '';
        do {
            text = JSON.stringify({ k: message.k, h: message.h, s: message.s, i: some });
            some = some.slice(0, some.length - 1);
        } while (text.length >= 2000 && some.length);
        if (text !== stored && text.length < 2000) {
            stored = text;
            file('writeText', { uri: STORE, text: text, success: function () {}, fail: function () {} });
        }
    },
    // The first question can get lost while the connection is being made
    retry(times) {
        var that = this;
        setTimeout(function () {
            if (!answered && !that.failed && path.length === 1) {
                that.ask('');
                if (times > 1) {
                    that.retry(times - 1);
                }
            }
        }, 2000);
    },
    onDestroy() {
        clearInterval(timer);
        bridge.listen(null);
    },
    here() {
        return path[path.length - 1];
    },
    ask(tap) {
        var that = this;
        var message = { t: 'home', g: this.here() };
        if (tap) {
            message.e = tap;
        }
        bridge.send(message, function (ok) {
            if (!ok) {
                that.tell(OFFLINE, true);
            }
        });
    },
    // The watch's "if" and "show" take only a real true/false
    view(kind) {
        this.isList = kind === 'list';
        this.isDial = kind === 'dial';
        this.isPad = kind === 'pad';
        this.isKeys = kind === 'keys';
        this.isWheel = kind === 'wheel';
        this.isNote = kind === 'note';
        this.crown(kind);
    },
    // The crown goes to the list or to the hidden slider of a value, whichever has asked for it; a watch without this function is left alone
    crown(kind) {
        var that = this;
        setTimeout(function () {
            var part = that.$refs && (kind === 'dial' ? that.$refs.knob : that.$refs.rows);
            if (part && typeof part.rotation === 'function' && (kind === 'list' ? that.isList : kind === 'dial' ? that.isDial : !that.isList && !that.isDial)) {
                part.rotation({ focus: kind === 'list' || kind === 'dial' });
            }
        }, 100);
    },
    tell(text, failed) {
        this.note = text;
        this.failed = failed;
        this.stuck = failed && path.length > 1;
        shown = '';
        this.view('note');
    },
    again() {
        bridge.start();
        this.tell('Yükleniyor...', false);
        this.ask('');
    },
    // Leaving the screen sends what the crown was turned to
    finish() {
        turned = 0;
        if (goal) {
            var send = goal;
            goal = null;
            send();
        }
    },
    open(key) {
        this.finish();
        path.push(key);
        this.enter();
    },
    back() {
        if (path.length < 2 || !this.fresh(300)) {
            return;
        }
        this.finish();
        path.pop();
        this.enter();
    },
    // A screen seen before appears at once; the phone's answer then corrects it
    enter() {
        var that = this;
        var screen = this.here();
        opened = now();
        if (kept[screen]) {
            shown = '';
            this.draw(kept[screen]);
        } else {
            this.tell('Yükleniyor...', false);
            // An answer that got lost is asked for again
            setTimeout(function () {
                if (that.here() === screen && that.isNote && !that.failed) {
                    that.ask('');
                }
            }, 2500);
        }
        this.ask('');
    },
    keep(message) {
        var screen = this.here();
        if (!kept[screen]) {
            order.push(screen);
            if (order.length > KEEP) {
                // The main menu is the first one and stays
                delete kept[order.splice(1, 1)[0]];
            }
        }
        kept[screen] = message;
    },
    swipe(event) {
        if (event && event.direction === 'right') {
            this.back();
        }
    },
    receive(message) {
        if (message.g !== undefined && message.g !== this.here()) {
            return;
        }
        var first = !answered;
        var got = now();
        answered = true;
        if (first) {
            this.step('A');
        }
        if (message.x) {
            stale = false;
            this.tell(message.x, true);
            return;
        }
        if (message.k === 'dial' && now() - turned < 1500) {
            return;
        }
        if (message.k === 'list') {
            if (message.p === 0) {
                parts = [];
            }
            parts = parts.concat(message.i || []);
            if (message.p !== message.q - 1) {
                return;
            }
            message.i = parts;
        }
        this.keep(message);
        this.draw(message);
        if (first) {
            this.step('G');
            this.report('start ' + steps);
        } else if (opened) {
            this.report(this.here() + ' A' + (got - opened) + ' G' + (now() - opened));
        }
        opened = 0;
        if (path.length === 1) {
            if (stale) {
                stale = false;
                this.under = message.s || '';
                this.hasUnder = this.under !== '';
            }
            if (message.k === 'list' && message.i.length) {
                this.store(message);
            }
        }
    },
    draw(message) {
        // Redrawn only when something changed, so a list keeps its scroll position
        var text = JSON.stringify(message.k === 'list' ? [message.h, message.s, message.i] : message);
        if (text === shown) {
            return;
        }
        shown = text;
        this.title = message.h || '';
        this.under = message.s || '';
        this.hasUnder = this.under !== '';
        this.deep = path.length > 1;
        if (message.k === 'list') {
            rows = message.i;
            var same = flash < 0 && place === this.here() && JSON.stringify(rows) === drawn;
            flash = -1;
            if (!same) {
                this.drawList();
            }
            this.view(rows.length ? 'list' : 'note');
            if (!rows.length) {
                this.tell('Burada gösterilecek bir şey yok.', true);
            }
        } else if (message.k === 'dial') {
            this.drawDial(message);
            this.view('dial');
        } else if (message.k === 'keys') {
            this.drawKeys(message.b);
            this.view('keys');
        } else if (message.k === 'wheel') {
            this.drawWheel(message);
            this.view('wheel');
        } else if (message.k === 'pad') {
            this.drawPad(message);
            this.view('pad');
        }
    },
    drawList() {
        var list = [];
        for (var i = 0; i < rows.length; i++) {
            if (rows[i][3] === TILE) {
                // Shortcuts stand in pairs
                var two = i + 1 < rows.length && rows[i + 1][3] === TILE;
                list.push(this.duo(i, two));
                i += two ? 1 : 0;
            } else {
                list.push(this.line(rows[i], i));
            }
        }
        // Room below the last row, so it can be scrolled up to the middle of the round screen
        list.push(this.fill({ b: '#000000', f: '#000000', c: '#000000', z: '400px' }));
        drawn = JSON.stringify(rows);
        drawing++;
        if (place !== this.here() && list.length > FIRST + 1) {
            // A new screen: what is visible first, the rest once it is on the display
            var that = this;
            var turnOf = drawing;
            this.items = list.slice(0, FIRST);
            setTimeout(function () {
                if (turnOf === drawing) {
                    that.items = list;
                }
            }, 60);
        } else {
            this.items = list;
        }
        place = this.here();
    },
    // Every row carries every field: the watch does not take a missing one
    fill(some) {
        var all = {
            duo: false, both: false, one: true, x: 0, n: '', s: '', b: '#1D2127', d: '#1D2127', i: picture('ayar'), f: '#FFFFFF', c: '#8E99A8', z: '410px', w: '300px',
            pic: false, long: false, short: false, two: false, yes: false, no: false,
            x1: 0, n1: '', b1: '#1D2127', d1: '#1D2127', i1: picture('ayar'), h1: '40px', x2: 0, n2: '', b2: '#1D2127', d2: '#1D2127', i2: picture('ayar'), h2: '40px'
        };
        for (var key in some) {
            all[key] = some[key];
        }
        return all;
    },
    duo(index, two) {
        var item = this.fill({ duo: true, one: false, both: two });
        for (var n = 0; n < (two ? 2 : 1); n++) {
            var row = rows[index + n];
            var end = String(n + 1);
            var on = row[4] === 1;
            var color = on && row[6] ? row[6] : row[5] === 'isik' && !on ? '#4A515C' : DOTS[row[5]] || '#69727F';
            item['x' + end] = index + n;
            item['n' + end] = row[1];
            item['b' + end] = flash === index + n ? '#1F4A33' : on ? '#2F3B4E' : '#1D2127';
            item['d' + end] = color;
            item['i' + end] = picture(row[5] === 'isik' && bright(color) ? 'isikk' : row[5]);
            item['h' + end] = row[1].indexOf(' ') > 0 ? '80px' : '40px';
        }
        return item;
    },
    line(row, index) {
        var kind = row[3];
        var sent = flash === index;
        var on = row[4] === 1;
        var icon = row[5] || '';
        var hasSwitch = kind === TOGGLE || kind === BOTH;
        // A long name gets both lines when the second one would only repeat what the switch shows
        var long = !sent && row[1].length > 15 && (kind === TOGGLE || kind === RUN);
        var width = icon ? '276px' : hasSwitch ? '264px' : '370px';
        return this.fill({
            x: index,
            n: row[1],
            s: sent ? 'Gönderildi' : row[2],
            b: sent ? '#1F4A33' : kind === STILL ? '#101215' : on ? '#2A3342' : '#1D2127',
            d: DOTS[icon] || '#1D2127',
            i: picture(icon || 'ayar'),
            f: kind === STILL ? '#6B7280' : '#FFFFFF',
            c: sent ? '#7BE0A0' : kind === STILL ? '#6B7280' : on ? '#FFD34D' : '#8E99A8',
            z: hasSwitch ? '308px' : '410px',
            w: width,
            pic: icon !== '',
            long: long,
            short: !long,
            two: !long && (sent || row[2] !== ''),
            yes: hasSwitch && on,
            no: hasSwitch && !on
        });
    },
    drawDial(message) {
        device = message.e;
        this.write(String(message.v) + (message.u || ''));
        var range = message.m || [];
        this.turn = range.length ? Math.round((range[3] - range[0]) * 100 / (range[1] - range[0])) : 0;
        this.share = message.c;
        this.ringColor = message.w ? message.r || '#FF9F2E' : '#69727F';
        buttons = message.b || [];
        // A lamp with colours shows them right here
        var swatches = [];
        var colors = message.f || [];
        for (var n = 0; n < colors.length; n++) {
            swatches.push({ k: n, b: colors[n][1] });
        }
        this.vivid = colors.length > 0;
        this.plain = colors.length === 0;
        this.dabs = swatches;
        this.powerColor = message.w ? '#2E9E57' : '#3A414C';
        var chips = [];
        for (var j = 0; j < buttons.length; j++) {
            var on = buttons[j][2] === 1;
            chips.push({
                n: buttons[j][1], w: buttons.length > 2 ? '100px' : '150px',
                b: on ? '#FF9F2E' : '#2B3038', f: on ? '#000000' : '#FFFFFF'
            });
        }
        this.chips = chips;
    },
    write(text) {
        var list = [];
        for (var i = 0; i < text.length; i++) {
            var sign = text.charAt(i);
            list.push({ i: picture(FILES[sign] || 'n' + sign), w: WIDTHS[sign] || (sign === '°' ? '24px' : '34px') });
        }
        this.digits = list;
    },
    // The crown moved the hidden slider: 0 to 100 is the whole range of the device
    spin(event) {
        var dial = kept[this.here()];
        var range = dial && dial.m;
        var part = event && (event.value === undefined ? event.progress : event.value);
        if (!this.isDial || !range || !range.length || typeof part !== 'number') {
            return;
        }
        var value = range[0] + Math.round((range[1] - range[0]) * part / 100 / range[2]) * range[2];
        value = Math.round(Math.max(range[0], Math.min(range[1], value)) * 1000) / 1000;
        this.turn = part;
        turned = now();
        waiting = turned;
        if (value === range[3]) {
            return;
        }
        range[3] = value;
        var text = String(Math.round(value * 10) / 10).replace('.', ',');
        if (String(dial.v).indexOf(':') > 0) {
            text = String(100 + Math.floor(value / 60)).substring(1) + ':' + String(100 + value % 60).substring(1);
        }
        dial.v = text;
        dial.c = part;
        this.write(text + (dial.u || ''));
        this.share = part;
        shown = '';
        // While it turns, a value goes out three times a second at most, and the last one always does
        var that = this;
        var tap = device + '#v:' + value;
        var screen = this.here();
        goal = function () {
            if (that.here() === screen) {
                that.act(tap);
            }
        };
        if (!sender) {
            sender = setTimeout(function () {
                var send = goal;
                sender = null;
                goal = null;
                if (send) {
                    send();
                }
            }, 300);
        }
    },
    // Up to twelve strong colours around the edge, the soft ones inside, the way back in the middle
    drawWheel(message) {
        paints = message;
        var outside = [];
        var inside = [];
        for (var i = 0; i < message.c.length; i++) {
            var place = this.place(i);
            (i < message.n ? outside : inside).push({ k: i, b: message.c[i][1], x: (place[0] - (i < message.n ? 41 : 32)) + 'px', y: (place[1] - (i < message.n ? 41 : 32)) + 'px' });
        }
        this.ring = outside;
        this.core = inside;
        this.choose(message.v);
    },
    // Middle of a colour on the screen
    place(index) {
        var outer = index < paints.n;
        var count = outer ? paints.n : paints.c.length - paints.n;
        var angle = (outer ? index : index - paints.n + 0.5) * 2 * Math.PI / count;
        var far = outer ? 184 : 95;
        return [Math.round(233 + far * Math.sin(angle)), Math.round(233 - far * Math.cos(angle))];
    },
    choose(color) {
        var found = -1;
        for (var i = 0; i < paints.c.length; i++) {
            if (paints.c[i][1] === color) {
                found = i;
            }
        }
        this.chosen = color || '#3A414C';
        this.haloBig = found >= 0 && found < paints.n;
        this.haloSmall = found >= paints.n;
        if (found >= 0) {
            var place = this.place(found);
            var half = found < paints.n ? 48 : 39;
            this.haloX = (place[0] - half) + 'px';
            this.haloY = (place[1] - half) + 'px';
        }
    },
    // The choice shows at once; of several quick taps the phone sends only the last
    paint(index) {
        if (!this.isWheel || !paints || !paints.c[index] || !this.fresh(80)) {
            return;
        }
        var color = paints.c[index][1];
        buzz();
        this.act(paints.e + paints.c[index][0]);
        if (!this.isWheel) {
            return;
        }
        paints.v = color;
        this.choose(color);
        this.recolor(color);
    },
    // The lamp's own screen takes the colour over before the phone says so
    recolor(color) {
        var dial = kept['d:' + paints.e.split('#')[0]];
        if (dial) {
            dial.r = color;
            dial.w = 1;
        }
    },
    dab(index) {
        var dial = kept[this.here()];
        if (!this.isDial || !dial || !dial.f || !dial.f[index] || !this.fresh(80)) {
            return;
        }
        buzz();
        this.act(device + '#c:' + dial.f[index][0]);
        this.ringColor = dial.f[index][1];
        shown = '';
    },
    wheel() {
        if (this.isDial && this.fresh(300)) {
            this.open('w:' + device);
        }
    },
    quick(index) {
        var row = rows[index];
        // Letting go after a long press may count as a tap on the screen that was left
        if (!this.isList || !row || row[3] !== TILE || !this.fresh(500)) {
            return;
        }
        buzz();
        this.act(row[0]);
        if (!this.isList) {
            return;
        }
        if (row[0].slice(-2) === '#t') {
            rows[index] = [row[0], row[1], row[2], row[3], row[4] ? 0 : 1, row[5], row[6]];
        } else {
            flash = index;
        }
        shown = '';
        this.drawList();
    },
    hold(index) {
        var row = rows[index];
        if (this.isList && row && row[3] === TILE && row[2]) {
            tapped = now();
            buzz();
            this.open(row[2]);
        }
    },
    drawPad(message) {
        var keys = ',' + message.a.join(',') + ',';
        this.kback = keys.indexOf(',back,') >= 0;
        this.kmenu = keys.indexOf(',menu,') >= 0;
        this.kok = keys.indexOf(',ok,') >= 0;
        this.kvol = keys.indexOf(',vup,') >= 0 && keys.indexOf(',vdown,') >= 0;
        this.kpower = keys.indexOf(',power,') >= 0;
        this.menuText = message.m || 'Menü';
    },
    // Three keys or fewer lie below each other, more in rows of three; all of them fit on the screen
    drawKeys(keys) {
        buttons = keys;
        var stacked = keys.length < 4;
        var lines = [[], [], []];
        for (var i = 0; i < keys.length; i++) {
            var look = LOOKS[keys[i][2]] || ['#2B3038', '#FFFFFF'];
            // Any other colour comes as "#RRGGBB"; dark letters on a light one
            if (keys[i][2].charAt(0) === '#') {
                look = [keys[i][2], parseInt(keys[i][2].substring(3, 5), 16) > 176 ? '#000000' : '#FFFFFF'];
            }
            var disc = keys[i][2] === 'pal';
            var arrow = keys[i][2] === 'up' || keys[i][2] === 'down' || keys[i][2] === 'stop';
            lines[stacked ? i : Math.floor(i / 3)].push({
                k: i, n: keys[i][1], b: look[0], f: look[1], w: stacked ? '300px' : '118px', h: '98px', t: disc ? '0px' : stacked ? (arrow ? '130px' : '260px') : '112px',
                pic: arrow || disc, i: picture(disc ? 'cark44' : arrow ? keys[i][2] : 'ayar')
            });
        }
        this.keys0 = lines[0];
        this.keys1 = lines[1];
        this.keys2 = lines[2];
        this.titleColor = '#FFFFFF';
    },
    hit(position) {
        var that = this;
        var button = buttons[position];
        if (!button || !this.fresh(250)) {
            return;
        }
        if (button[0].indexOf('x:') === 0 || button[0].indexOf('w:') === 0) {
            this.open(button[0]);
            return;
        }
        var title = this.title;
        var screen = this.here();
        buzz();
        this.act(button[0]);
        if (!this.isKeys) {
            return;
        }
        if (title.indexOf(': ') < 0) {
            this.title = (button[1] || 'Renk') + ': gitti';
            this.titleColor = '#7BE0A0';
            setTimeout(function () {
                if (that.here() === screen && that.isKeys) {
                    that.title = title;
                    that.titleColor = '#FFFFFF';
                }
            }, 1200);
        }
    },
    // False for the second half of an accidental double tap
    fresh(pause) {
        var time = now();
        if (time - tapped < pause) {
            return false;
        }
        tapped = time;
        return true;
    },
    act(tap) {
        waiting = now();
        this.ask(tap);
    },
    tap(position) {
        var row = rows[position];
        if (!row || !this.fresh(500)) {
            return;
        }
        if (row[3] === OPEN) {
            this.open(row[0]);
        } else if (row[3] === BOTH) {
            this.open('d:' + row[0]);
        } else if (row[3] === TOGGLE) {
            this.toggle(position);
        } else if (row[3] === RUN) {
            buzz();
            this.act(row[0].indexOf('#') > 0 ? row[0] : row[0] + '#r');
            flash = position;
            shown = '';
            this.drawList();
        }
    },
    flip(position) {
        if (rows[position] && this.fresh(500)) {
            this.toggle(position);
        }
    },
    // The switch moves at once; the phone's answer corrects it if the device did not follow
    toggle(position) {
        var row = rows[position];
        buzz();
        this.act(row[0] + '#t');
        rows[position] = [row[0], row[1], row[4] ? 'Kapalı' : 'Açık', row[3], row[4] ? 0 : 1, row[5]];
        shown = '';
        this.drawList();
    },
    less() {
        this.move('down');
    },
    more() {
        this.move('up');
    },
    move(way) {
        if (this.fresh(120)) {
            this.finish();
            buzz();
            this.act(device + '#' + way);
        }
    },
    chip(position) {
        var button = buttons[position];
        if (!button || !this.fresh(500)) {
            return;
        }
        if (button[0].indexOf('o:') === 0) {
            this.open(button[0]);
        } else {
            this.finish();
            this.act(button[0]);
        }
    },
    press(key) {
        if (this.fresh(120)) {
            buzz();
            this.act(this.here() + '#' + key);
        }
    }
};
