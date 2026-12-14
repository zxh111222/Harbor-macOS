'use strict';
(() => {
  const send = m => window.webkit.messageHandlers.harbor.postMessage(m);
  const terminal = new Terminal({
    fontFamily: '"SF Mono", Menlo, "PingFang SC", monospace',
    fontSize: 14, fontWeight: 450, lineHeight: 1.19, cursorBlink: true, cursorStyle: 'block',
    cursorInactiveStyle: 'outline', scrollback: 10000, macOptionIsMeta: true,
    allowProposedApi: true, allowTransparency: false, smoothScrollDuration: 45,
    theme: {
      background:'#101d2c', foreground:'#e2ecf6', cursor:'#57e2c6', cursorAccent:'#12263a',
      selectionBackground:'#335572', selectionInactiveBackground:'#273d54',
      black:'#243649', red:'#ff868b', green:'#76ddb9', yellow:'#f7cd7c',
      blue:'#7ebaff', magenta:'#cca2fc', cyan:'#67d3e7', white:'#cdd9e9',
      brightBlack:'#78889e', brightRed:'#ff9a9c', brightGreen:'#94ebc6', brightYellow:'#ffe09c',
      brightBlue:'#9fcbff', brightMagenta:'#e0c3ff', brightCyan:'#9de9f6', brightWhite:'#ffffff'
    }
  });
  const fit = new FitAddon.FitAddon();
  const search = new SearchAddon.SearchAddon();
  terminal.loadAddon(fit);
  terminal.loadAddon(search);
  const el = document.getElementById('terminal');
  terminal.open(el);
  const encoder = new TextEncoder();
  const b64 = bytes => {
    let s = '';
    for (let i=0; i<bytes.length; i+=16384) s += String.fromCharCode(...bytes.subarray(i,i+16384));
    return btoa(s);
  };
  const asBytes = s => Uint8Array.from(atob(s), c=>c.charCodeAt(0));
  terminal.onData(data => send({op:'input',data:b64(encoder.encode(data))}));
  terminal.onBinary(data => send({op:'input',data:btoa(data)}));
  terminal.onResize(({cols,rows}) => send({op:'resize',cols,rows}));
  terminal.onTitleChange(value => send({op:'title',value:value.slice(0,150)}));
  terminal.attachCustomKeyEventHandler(e => !e.metaKey);
  window.addEventListener('paste', e=>{
    e.preventDefault();
    e.stopImmediatePropagation();
    send({op:'paste',value:e.clipboardData.getData('text/plain')});
  }, true);
  window.addEventListener('contextmenu', e=>{
    e.preventDefault();
    send({op:'menu',selected:terminal.hasSelection()});
  });
  window.addEventListener('drop', e=>e.preventDefault());
  window.addEventListener('dragover', e=>e.preventDefault());
  search.onDidChangeResults(({resultIndex,resultCount})=>send({op:'results',resultIndex,resultCount}));
  const resize = () => {
    if (el.clientWidth<60 || el.clientHeight<36) return;
    fit.fit();
  };
  let frame;
  new ResizeObserver(()=>{cancelAnimationFrame(frame);frame=requestAnimationFrame(resize)}).observe(el);
  window.harbor = {
    write: s => new Promise(resolve=>terminal.write(asBytes(s),()=>resolve(true))),
    focus: ()=>{resize();terminal.focus()},
    resize: size=>{terminal.options.fontSize=size;resize()},
    paste: v=>terminal.paste(v), copy: ()=>terminal.getSelection(), all: ()=>terminal.selectAll(),
    clear: ()=>terminal.clear(),
    find: (query,previous)=>{
      if (!query) {search.clearDecorations();terminal.clearSelection();return false}
      const options={decorations:{matchBackground:'#3d506b',matchOverviewRuler:'#92c5fa',
        activeMatchBackground:'#8a5926',activeMatchColorOverviewRuler:'#f7cd7c'}};
      return previous?search.findPrevious(query,options):search.findNext(query,options);
    }
  };
  resize();
  send({op:'ready',cols:terminal.cols,rows:terminal.rows});
})();
