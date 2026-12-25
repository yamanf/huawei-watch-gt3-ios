import bridge from '../../common/bridge.js';

var NAMES = { running: 'Çalışıyor', done: 'Bitti', waiting: 'Seni bekliyor', unknown: 'Belirsiz', none: 'Oturum yok', offline: 'Bağlantı yok', draft: 'Gönderilsin mi?', ready: 'Asistan' };
var COLORS = { ready: '#D97757', running: '#D97757', done: '#7DBB7A', waiting: '#F2B84B', draft: '#F2B84B' };
var GREY = '#A39B92';
var WHITE = '#F5F1EB';
var CLAY = '#BC5B3A';
var LINE = 360;       // room for one line of text, in pixels
var VIEW = 6;         // lines of an answer on the screen at once
var ROWS = 4;         // lines on one page of a step to approve
var GUARD = 1200;     // taps this soon after the buttons changed were meant for the old ones
var timer = null;
var sentAt = 0;
var sentLast = 0;
var last = null;
var pages = [[]];
var index = 0;
var request = '';
var draft = false;
var askedAt = 0;
var viewAt = 0;       // when the approval buttons and the normal ones last changed places
var leftAt = 0;       // when the left button last changed what it does
var action = 'chat';
var ASSIST = 'assist';
var chosen = ASSIST;  // the assistant, a chat picked in the menu, or empty for the chat used last
var chosenName = 'Asistan';
var HINT = 'Mikrofona bas ve söyle: Salon ışığını kapat.';
var auto = false;     // whether the watch rings for a question as soon as the app opens
var chats = [];
var kept = {};        // the last answer of every chat, so that it appears at once
var before = '';      // the state shown before, to feel a change
var beat = 0;
var alive = false;
var SPARKS = ['spark', 'spark2', 'spark3', 'spark2'];
var LEFT = { stop: 'stop', summary: 'lines', continue: 'play', chat: 'chat' };
var QUICK = [
    ['summary', 'lines', 'Özetle', 'Özet isteniyor...'], ['next', 'next', 'Sırada ne var', 'Sıradaki adım soruluyor...'],
    ['changes', 'diff', 'Ne değişti', 'Değişiklikler soruluyor...'], ['test', 'check', 'Test et', 'Test isteği gönderiliyor...']
];
var drawn = '';

function now() {
    return new Date().getTime();
}

// Short for a tap, long when Claude has finished or waits for an answer
function buzz(mode) {
    try {
        requireModule('@system.vibrator').vibrate({ mode: mode });
    } catch (e) {}
}

function ago(minutes) {
    if (minutes < 1) {
        return 'şimdi';
    }
    return minutes < 60 ? minutes + ' dk' : minutes < 1440 ? Math.floor(minutes / 60) + ' sa' : Math.floor(minutes / 1440) + ' gün';
}

function picture(name) {
    return '/common/images/' + name + '.png';
}

// Width of a character at 30px, on the wide side: the watch cannot measure text
function wide(ch) {
    if (ch === ' ') {
        return 9;
    }
    if ('iıljI.,:;|!\'`İ'.indexOf(ch) >= 0) {
        return 11;
    }
    if ('rtf()[]{}/\\-"*°'.indexOf(ch) >= 0) {
        return 15;
    }
    if ('mwMWÆæŒœ@%'.indexOf(ch) >= 0) {
        return 31;
    }
    var code = ch.charCodeAt(0);
    if (code > 0x24F) {
        return 32;
    }
    return (code > 0x40 && code < 0x5B) || code > 0xBF || '&+=~<>#$'.indexOf(ch) >= 0 ? 23 : 19;
}

// Lines that fit the screen. Every character stays: together the lines are the text again
function wrap(text) {
    var out = [];
    var line = '';
    var width = 0;
    var cut = 0;
    for (var i = 0; i < text.length; i++) {
        var ch = text.charAt(i);
        if (ch === '\n') {
            out.push(line);
            line = '';
            width = 0;
            cut = 0;
            continue;
        }
        while (ch !== ' ' && line && width + wide(ch) > LINE) {
            var end = cut || line.length;
            out.push(line.substring(0, end));
            line = line.substring(end);
            cut = 0;
            width = 0;
            for (var j = 0; j < line.length; j++) {
                width += wide(line.charAt(j));
            }
        }
        line += ch;
        width += wide(ch);
        if (ch === ' ') {
            cut = line.length;
        }
    }
    out.push(line);
    return out;
}

// Short texts are centred, longer ones read better from the left
function rows(list, color, mid) {
    var out = [];
    for (var i = 0; i < list.length; i++) {
        out.push({ t: list[i], c: color, mid: mid, side: !mid });
    }
    return out;
}

export default {
    data: {
        isList: true,
        isAsk: false,
        name: 'Claude',
        nameWidth: '330px',
        state: 'Asistan',
        color: '#D97757',
        share: 0,
        items: [],
        lines: [],
        page: '',
        more: false,
        busy: false,
        tint: CLAY,
        yes: 'Onayla',
        no: 'Reddet',
        leftIcon: picture('chat'),
        spark: picture('spark'),
        turn: 50,
        isMenu: false,
        isHome: true,
        entries: []
    },
    onInit() {
        var that = this;
        bridge.listen(function (message) {
            if (message.t === 'claude') {
                that.receive(message);
            }
        });
        bridge.start(function (problem) {
            if (problem) {
                that.fail();
            }
        });
        // There at once, before the phone has answered
        this.name = ' ';
        this.show(HINT);
        this.ask('open');
        // Every 3 seconds while Claude works, otherwise every 6
        timer = setInterval(function () {
            if (before === 'running' || now() - sentLast > 5000) {
                that.ask('status');
            }
        }, 3000);
        alive = true;
        this.pulse();
    },
    // The mark turns while Claude works
    pulse() {
        var that = this;
        setTimeout(function () {
            if (!alive) {
                return;
            }
            var turning = before === 'running' && that.color === COLORS.running && !that.isMenu;
            beat = turning ? (beat + 1) % SPARKS.length : 0;
            that.spark = picture(SPARKS[beat]);
            that.pulse();
        }, 400);
    },
    onDestroy() {
        alive = false;
        clearInterval(timer);
        bridge.listen(null);
    },
    receive(message) {
        if (message.k === 'list') {
            chats = message.l || [];
            auto = message.u === 1;
            if (this.isMenu) {
                this.drawMenu();
            }
            return;
        }
        // An answer about the chat that was left; a step to approve counts for every chat
        if (message.o !== undefined && message.o !== chosen && !message.a) {
            return;
        }
        sentAt = 0;
        if (!message.a && !message.d) {
            kept[chosen] = message;
        }
        this.accept(message);
    },
    accept(message) {
        var speaking = message.d || (message.n === 'Konuş' && chosen);
        this.name = message.d && chosen === ASSIST ? 'Asistan' : speaking && chosenName ? 'Konuş: ' + chosenName : message.n || 'Claude';
        this.state = NAMES[message.s] || 'Belirsiz';
        this.color = COLORS[message.s] || GREY;
        this.busy = message.j === true;
        // Only work started from the watch can be stopped here
        this.setLeft(chosen === ASSIST ? 'chat' : this.busy ? 'stop' : message.s === 'running' ? 'summary' : 'continue');
        if ((message.s === 'waiting' || message.s === 'done') && before && before !== message.s) {
            buzz('long');
        }
        before = message.s;
        var id = message.a || message.d || '';
        if (id && this.isMenu) {
            this.close();
        }
        if (id !== request) {
            request = id;
            draft = !message.a && request !== '';
            this.no = draft ? 'Sil' : 'Reddet';
            askedAt = now();
            last = null;
        }
        this.show(message.x || 'Gösterilecek metin yok.');
    },
    setLeft(next) {
        if (next !== action) {
            action = next;
            leftAt = now();
            this.leftIcon = picture(LEFT[next]);
        }
    },
    // The same text keeps its page while the status refreshes
    show(text) {
        var fresh = text !== last;
        if (fresh) {
            last = text;
            index = 0;
            var all = wrap(text);
            pages = [];
            for (var i = 0; i < all.length; i += ROWS) {
                pages.push(all.slice(i, i + ROWS));
            }
            askedAt = now();
        }
        var asking = request !== '';
        if (asking !== this.isAsk) {
            viewAt = now();
        }
        // Drawn again only when something changed, so the list keeps its scroll position
        var key = [text, asking, index, this.name, this.color].join('\n');
        if (key === drawn) {
            return;
        }
        drawn = key;
        if (asking) {
            this.drawPage();
        } else {
            this.drawList(text);
        }
        this.isAsk = asking;
        this.isList = !asking;
        this.isHome = this.isList && !this.isMenu;
        if (!this.isMenu) {
            this.crown(asking ? 'knob' : 'rows', fresh);
        }
    },
    drawList(text) {
        this.share = this.color === GREY ? 0 : 100;
        var name = wrap(this.name);
        if (name.length > 2) {
            name = [name[0], name[1].substring(0, name[1].length - 3) + '...'];
        }
        var body = wrap(text);
        var mid = name.length + body.length < 5;
        // A short text stands in the middle
        var above = [];
        for (var i = 0; mid && i < Math.floor((VIEW - name.length - body.length) / 2); i++) {
            above.push(' ');
        }
        this.items = rows(above, GREY, true).concat(rows(name, GREY, mid)).concat(rows(body, WHITE, mid));
    },
    drawPage() {
        var end = index === pages.length - 1;
        this.lines = rows(pages[index], WHITE, pages.length === 1 && pages[0].length < 3);
        this.more = pages.length > 1;
        this.page = (index + 1) + '/' + pages.length;
        this.nameWidth = this.more ? '240px' : '330px';
        this.share = Math.round((index + 1) * 100 / pages.length);
        // Clay marks the button that answers; turning the page is a grey one
        this.tint = end ? CLAY : '#3A342F';
        // Approving is possible only on the last page, after the whole step was shown
        this.yes = !end ? 'Devamı' : (draft ? 'Gönder' : 'Onayla');
    },
    // The crown goes to the answer, the menu or, for a step to approve, a hidden slider that turns its pages.
    // A watch without these functions is left alone
    crown(part, fresh) {
        var that = this;
        setTimeout(function () {
            var wanted = that.isMenu ? 'menu' : that.isAsk ? 'knob' : 'rows';
            var target = that.$refs && that.$refs[part];
            if (!target || part !== wanted) {
                return;
            }
            if (typeof target.rotation === 'function') {
                target.rotation({ focus: true });
            }
            if (part !== 'knob' && fresh && typeof target.scrollTo === 'function') {
                target.scrollTo({ index: 0 });
            }
        }, 100);
    },
    // One page per turn, forwards and back, never past one unseen
    spin(event) {
        var part = event && (event.value === undefined ? event.progress : event.value);
        if (!this.isAsk || this.isMenu || typeof part !== 'number' || Math.abs(part - this.turn) < 5) {
            return;
        }
        var way = part > this.turn ? 1 : -1;
        // The slider goes back to the middle; the same number again would not reach it
        this.turn = this.turn === 50 ? 51 : 50;
        if (index + way >= 0 && index + way < pages.length) {
            this.go(way);
        }
    },
    // A double tap must not skip a page unseen
    next() {
        this.go(1);
    },
    go(way) {
        if (!request || now() - askedAt < 500) {
            return;
        }
        index = (index + way + pages.length) % pages.length;
        askedAt = now();
        this.show(last);
    },
    fail() {
        sentAt = 0;
        before = '';
        if (this.isMenu) {
            this.close();
        }
        request = '';
        this.name = 'Claude';
        this.state = 'Bağlantı yok';
        this.color = GREY;
        this.show('Telefonda HuaSideload açık ve saate bağlı mı?');
    },
    // Every message names the chat it is about
    pack(command) {
        var message = { t: 'claude', c: command };
        if (chosen) {
            message.o = chosen;
        }
        return message;
    },
    ask(command) {
        var that = this;
        var time = now();
        // One status request at a time; an unanswered one is given up after 15 seconds
        if (command === 'status' && sentAt && time - sentAt < 15000) {
            return;
        }
        sentAt = time;
        sentLast = time;
        bridge.send(this.pack(command), function (ok) {
            if (!ok) {
                that.fail();
            }
        });
    },
    allow() {
        if (index < pages.length - 1) {
            this.next();
            return;
        }
        this.answer('allow');
    },
    deny() {
        this.answer('deny');
    },
    answer(word) {
        var that = this;
        // The buttons take the place of others: a tap meant for those must not answer
        if (!request || now() - askedAt < GUARD) {
            return;
        }
        var id = request;
        request = '';
        buzz('short');
        before = '';
        this.state = 'Gönderiliyor';
        this.color = COLORS.running;
        this.show((draft ? 'Metin ' : 'Cevabın ') + (draft && word === 'deny' ? 'siliniyor...' : 'gönderiliyor...'));
        sentAt = now();
        var message = this.pack(word);
        if (draft) {
            message.c = word === 'allow' ? 'send' : 'drop';
            message.d = id;
        } else {
            message.a = id;
        }
        bridge.send(message, function (ok) {
            if (!ok) {
                that.fail();
            }
        });
    },
    // The second half of a double tap on Onayla or Reddet lands on the buttons below it
    press(command, text) {
        if (now() - viewAt < GUARD) {
            return;
        }
        buzz('short');
        this.state = command === 'talk' ? 'Konuş' : 'Gönderiliyor';
        this.color = COLORS.running;
        this.show(request ? last : text);
        this.ask(command);
    },
    talk() {
        this.press('talk', 'Saat çalınca aç ve konuş.');
    },
    left() {
        if (now() - leftAt < GUARD) {
            return;
        }
        if (action === 'chat') {
            this.choose(-1);
        } else if (action === 'stop') {
            this.stop();
        } else if (action === 'summary') {
            this.press('summary', QUICK[0][3]);
        } else {
            this.press('continue', 'Devam isteği gönderiliyor...');
        }
    },
    menu() {
        if (request || now() - viewAt < GUARD) {
            return;
        }
        buzz('short');
        this.isMenu = true;
        this.isHome = false;
        viewAt = now();
        this.drawMenu();
        this.crown('menu', true);
        bridge.send({ t: 'claude', c: 'list' }, function () {});
    },
    close() {
        this.isMenu = false;
        this.isHome = this.isList;
        // The same tap must not reach the buttons below
        viewAt = now() - GUARD + 400;
        this.crown(this.isAsk ? 'knob' : 'rows', false);
    },
    // Every entry carries every field: the watch does not take a missing one
    entry(some) {
        var all = {
            duo: false, x1: 0, i1: picture('lines'), n1: '', h1: '40px', x2: 0, i2: picture('lines'), n2: '', h2: '40px',
            head: false, chat: false, x: 0, n: '', s: '', b: '#1C1917', c: GREY
        };
        for (var key in some) {
            all[key] = some[key];
        }
        return all;
    },
    drawMenu() {
        var that = this;
        var list = [];
        var row = function (position, name, sub, color, marked) {
            list.push(that.entry({ chat: true, x: position, n: name, s: sub, c: color, b: marked ? '#4A3228' : '#1C1917' }));
        };
        row(-2, 'Asistan', 'Ev, soru, hatırlatma', COLORS.ready, chosen === ASSIST);
        for (var i = 0; i < QUICK.length; i += 2) {
            list.push(this.entry({
                duo: true,
                x1: i, i1: picture(QUICK[i][1]), n1: QUICK[i][2], h1: QUICK[i][2].length > 7 ? '80px' : '40px',
                x2: i + 1, i2: picture(QUICK[i + 1][1]), n2: QUICK[i + 1][2], h2: QUICK[i + 1][2].length > 7 ? '80px' : '40px'
            }));
        }
        if (!chats.length) {
            list.push(this.entry({ head: true, n: 'Sohbetler alınıyor...' }));
        } else {
            row(-1, 'En son sohbet', 'Kendiliğinden', GREY, chosen === '');
        }
        for (var j = 0; j < chats.length; j++) {
            var chat = chats[j];
            row(j, chat[1], (NAMES[chat[2]] || 'Belirsiz') + (chat[2] === 'running' ? '' : ', ' + ago(chat[3])), COLORS[chat[2]] || GREY, chat[0] === chosen);
        }
        if (chats.length) {
            row(-3, 'Açılınca dinle', auto ? 'Açık' : 'Kapalı', auto ? COLORS.done : GREY, false);
        }
        // Room below, so the last one can be scrolled up to the middle of the round screen
        list.push(this.entry({ head: true, n: ' ' }));
        this.entries = list;
    },
    quick(position) {
        if (!this.isMenu || now() - viewAt < 400) {
            return;
        }
        if (chosen === ASSIST) {
            // These are about a chat: the one used last
            this.turnTo('', '');
        }
        this.close();
        viewAt = 0;
        this.press(QUICK[position][0], QUICK[position][3]);
    },
    turnTo(chat, name) {
        chosen = chat;
        chosenName = name;
        before = '';
        sentAt = 0;
    },
    // A row of the menu: -2 the assistant, -1 the chat used last, -3 the switch for listening at once
    choose(position) {
        if (request || (this.isMenu && now() - viewAt < 400)) {
            return;
        }
        buzz('short');
        if (position === -3) {
            auto = !auto;
            this.drawMenu();
            bridge.send({ t: 'claude', c: 'auto' }, function () {});
            return;
        }
        this.turnTo(position === -2 ? ASSIST : position < 0 ? '' : chats[position][0], position === -2 ? 'Asistan' : position < 0 ? '' : chats[position][1]);
        this.close();
        if (kept[chosen]) {
            this.accept(kept[chosen]);
        } else {
            this.name = chosenName || 'Claude';
            this.state = 'Yükleniyor';
            this.color = GREY;
            this.setLeft(chosen === ASSIST ? 'chat' : 'continue');
            this.show('Son cevap getiriliyor...');
        }
        this.ask('status');
    },
    stop() {
        this.press('stop', 'Durduruluyor...');
    }
};
