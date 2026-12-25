// The watch takes a page from the value its script evaluates to. A minifier that turns (function(){…})() into
// !function(){…}() makes that value "false", and the watch shows a black screen. Usage: node check-watch-bundle.js <js/default folder>
const fs = require('fs'), path = require('path'), vm = require('vm');
let bad = 0;
function walk(dir) {
  for (const name of fs.readdirSync(dir)) {
    const file = path.join(dir, name);
    if (fs.statSync(file).isDirectory()) { walk(file); continue; }
    if (!name.endsWith('.js')) continue;
    const any = () => new Proxy(function () {}, { get: (t, k) => k === Symbol.toPrimitive ? () => '' : any(), apply: () => any(), construct: () => any() });
    const box = { requireNative: any, requireModule: any, $app_require$: any, setTimeout: any, setInterval: any, clearInterval: any, console };
    box.ViewModel = function ViewModel(options) { Object.assign(this, options); };
    box.global = box; box.globalThis = box;
    let page;
    try { page = vm.runInNewContext(fs.readFileSync(file, 'utf8'), box); } catch (e) { page = e; }
    const isPage = file.includes(path.sep + 'pages' + path.sep);
    const view = page && (page.default || page);
    const ok = view && typeof view === 'object' && !(view instanceof Error) && !view.stack && (!isPage || typeof view.render === 'function');
    if (!ok) { bad++; console.log('BROKEN ' + file + ': evaluates to ' + String(page)); }
  }
}
walk(process.argv[2]);
process.exit(bad ? 1 : 0);
