package main

import (
	"fmt"
	"html/template"
	"net/http"
	"strings"
)

func formatBytesHuman(n int64) string {
	if n < 0 {
		n = 0
	}
	const (
		kib = int64(1) << 10
		mib = int64(1) << 20
		gib = int64(1) << 30
	)
	switch {
	case n >= gib:
		return fmt.Sprintf("%.2f GiB", float64(n)/float64(gib))
	case n >= mib:
		return fmt.Sprintf("%.1f MiB", float64(n)/float64(mib))
	case n >= kib:
		return fmt.Sprintf("%.1f KiB", float64(n)/float64(kib))
	default:
		return fmt.Sprintf("%d B", n)
	}
}

var inviteLandingTemplate = template.Must(template.New("landing").Parse(`<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{{.Title}} · 序点同步网关</title>
<style>
:root{
  --paper:#FAF7F0;--chrome:#F2EDE2;--raised:#FFFDF9;
  --accent:#F3C64F;--accent-ink:#7A5300;--accent-soft:#FDF2D0;
  --ink:#221E17;--muted:#6E6557;--line:#E6DFCF;
  --ok:#2E7D5B;--ok-soft:#E7F4EE;--danger:#B43C2F;--danger-soft:#FCECE9;
}
*{box-sizing:border-box}
body{margin:0;background:var(--paper);color:var(--ink);font:15px/1.6 -apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC","Microsoft YaHei",sans-serif;min-height:100vh;display:flex;align-items:center;justify-content:center;padding:24px 16px}
.card{width:100%;max-width:680px;background:var(--raised);border:1px solid var(--line);border-radius:18px;padding:28px;box-shadow:0 8px 30px rgba(34,30,23,.06)}
.brand{display:flex;align-items:center;gap:10px;margin-bottom:14px}
.mark{width:28px;height:28px;border-radius:8px;background:var(--accent);display:grid;place-items:center;color:var(--ink)}
.eyebrow{font-size:12.5px;color:var(--muted);letter-spacing:.02em}
h1{margin:0 0 8px;font-family:Georgia,"Noto Serif SC","Songti SC",serif;font-size:24px;line-height:1.3;font-weight:700}
.desc{margin:0 0 18px;color:var(--muted);font-size:14.5px}
.meta{display:flex;flex-wrap:wrap;gap:8px;margin-bottom:18px}
.pill{display:inline-flex;align-items:center;gap:6px;padding:4px 11px;border-radius:999px;font-size:12.5px;background:var(--chrome);color:var(--ink);border:1px solid var(--line)}
.pill.warn{background:var(--accent-soft);color:var(--accent-ink);border-color:#EBD18A}
.pill.ok{background:var(--ok-soft);color:var(--ok);border-color:#B7DEC9}
.pill.danger{background:var(--danger-soft);color:var(--danger);border-color:#ECC2BC}
.banner{padding:12px 14px;border-radius:12px;margin-bottom:16px;font-size:13.5px;border:1px solid transparent}
.banner.danger{background:var(--danger-soft);color:var(--danger);border-color:#ECC2BC}
.banner.warn{background:var(--accent-soft);color:var(--accent-ink);border-color:#EBD18A}
.grid{display:grid;grid-template-columns:190px 1fr;gap:20px;align-items:start}
@media(max-width:600px){.grid{grid-template-columns:1fr}.qr-wrap{justify-self:center}}
.qr-wrap{background:#FFFDF9;border:1px solid var(--line);border-radius:14px;padding:12px;text-align:center}
.qr-box{width:164px;height:164px;display:flex;align-items:center;justify-content:center;margin:0 auto}
.qr-box svg{width:164px;height:164px;display:block}
.qr-hint{margin-top:8px;font-size:12px;color:var(--muted)}
label{display:block;font-size:12.5px;font-weight:600;color:var(--muted);margin-bottom:6px}
textarea{width:100%;height:88px;padding:10px 12px;border:1px solid var(--line);border-radius:10px;background:var(--paper);color:var(--ink);font:12.5px/1.5 ui-monospace,SFMono-Regular,Consolas,monospace;resize:none;word-break:break-all}
.actions{display:flex;flex-wrap:wrap;gap:10px;margin-top:12px}
.btn{appearance:none;border:1px solid var(--line);background:var(--chrome);color:var(--ink);padding:9px 16px;border-radius:10px;font:inherit;font-size:14px;font-weight:600;cursor:pointer;text-decoration:none;display:inline-flex;align-items:center;gap:6px;transition:transform .08s ease,opacity .15s ease}
.btn:active{transform:translateY(1px)}
.btn-primary{background:var(--ink);color:var(--paper);border-color:var(--ink)}
.btn-accent{background:var(--accent);color:var(--ink);border-color:#DFB23B}
.status{margin:10px 0 0;min-height:20px;font-size:13px;color:var(--ok)}
.status.err{color:var(--danger)}
.steps{margin:20px 0 0;padding:14px 16px 14px 32px;background:var(--paper);border-radius:12px;border:1px solid var(--line);font-size:13.5px;color:var(--muted)}
.steps li{margin:4px 0}
.mono{font-family:ui-monospace,SFMono-Regular,Consolas,monospace}
</style>
</head>
<body>
<main class="card">
  <div class="brand">
    <div class="mark" aria-hidden="true">
      <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3v3m0 12v3M3 12h3m12 0h3"/><circle cx="12" cy="12" r="4"/></svg>
    </div>
    <div>
      <div class="eyebrow">序点 SeqPoint 同步网关</div>
      <div class="mono" style="font-size:12.5px;color:var(--muted)">{{.Origin}}</div>
    </div>
  </div>
  <h1>{{.Title}}</h1>
  <p class="desc">{{.Description}}</p>
  <div class="meta">
    <span class="pill warn">{{.ValidityBadge}}</span>
    <span class="pill">{{.PurposeBadge}}</span>
    <span id="live-pill" class="pill" hidden></span>
  </div>
  <div id="http-banner" class="banner warn" hidden>当前为内网 HTTP 连接：连接凭据在局域网内传输，但你的便签、事项与附件正文始终在客户端端到端加密，网关无法解密内容。</div>
  <div id="expired-banner" class="banner danger" hidden>此加入链接已过期或已被使用，请在已连接的设备上重新打开「添加设备」生成新链接。</div>
  <div class="grid">
    <div class="qr-wrap">
      <div id="qr-box" class="qr-box"></div>
      <div class="qr-hint">用手机序点「扫一扫」</div>
    </div>
    <div>
      <label for="invite">完整同步链接（请核对上方网关域名后再使用）</label>
      <textarea id="invite" readonly onclick="this.select()"></textarea>
      <div class="actions">
        <button id="copy-btn" type="button" class="btn btn-primary" onclick="copyInvite()">一键复制链接</button>
        <a id="launch" class="btn btn-accent" href="seqpoint-gateway://open/paste">打开序点客户端</a>
      </div>
      <p id="copy-status" class="status" role="status"></p>
    </div>
  </div>
  <ol class="steps">
    <li>手机端：打开序点 →「设置 → 设备与同步」→ 点击「扫一扫」直接扫描左侧二维码。</li>
    <li>电脑端：点击「一键复制链接」，再打开序点「设置 → 设备与同步」粘贴并确认域名。</li>
    <li>{{.StepThree}}</li>
  </ol>
</main>
<script>
(function(){
  const isJoin = {{if .IsJoin}}true{{else}}false{{end}};
  const href = location.href;
  const input = document.getElementById('invite');
  input.value = href;
  if (location.protocol === 'http:' && location.hostname !== 'localhost' && location.hostname !== '127.0.0.1') {
    document.getElementById('http-banner').hidden = false;
  }

  // 纯 JS SHA-256（兜底非安全上下文 HTTP 下缺失的 crypto.subtle）。
  function sha256Bytes(msg){
    const K=[0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2];
    const H=[0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19];
    const bytes=new TextEncoder().encode(msg);
    const l=bytes.length, paddedLen=Math.ceil((l+9)/64)*64;
    const p=new Uint8Array(paddedLen); p.set(bytes); p[l]=0x80;
    const dv=new DataView(p.buffer); dv.setUint32(paddedLen-4,(l*8)>>>0,false); dv.setUint32(paddedLen-8,Math.floor(l*8/0x100000000),false);
    const W=new Uint32Array(64);
    const ror=(v,n)=>((v>>>n)|(v<<(32-n)))>>>0;
    for(let i=0;i<paddedLen;i+=64){
      for(let j=0;j<16;j++) W[j]=dv.getUint32(i+j*4,false);
      for(let j=16;j<64;j++){
        const s0=ror(W[j-15],7)^ror(W[j-15],18)^(W[j-15]>>>3);
        const s1=ror(W[j-2],17)^ror(W[j-2],19)^(W[j-2]>>>10);
        W[j]=(W[j-16]+s0+W[j-7]+s1)>>>0;
      }
      let [a,b,c,d,e,f,g,h]=H;
      for(let j=0;j<64;j++){
        const S1=ror(e,6)^ror(e,11)^ror(e,25);
        const ch=(e&f)^((~e)&g);
        const t1=(h+S1+ch+K[j]+W[j])>>>0;
        const S0=ror(a,2)^ror(a,13)^ror(a,22);
        const maj=(a&b)^(a&c)^(b&c);
        const t2=(S0+maj)>>>0;
        h=g;g=f;f=e;e=(d+t1)>>>0;d=c;c=b;b=a;a=(t1+t2)>>>0;
      }
      H[0]=(H[0]+a)>>>0;H[1]=(H[1]+b)>>>0;H[2]=(H[2]+c)>>>0;H[3]=(H[3]+d)>>>0;
      H[4]=(H[4]+e)>>>0;H[5]=(H[5]+f)>>>0;H[6]=(H[6]+g)>>>0;H[7]=(H[7]+h)>>>0;
    }
    const out=new Uint8Array(32), od=new DataView(out.buffer);
    for(let i=0;i<8;i++) od.setUint32(i*4,H[i],false);
    return out;
  }
  function b64url(u8){
    let s=''; for(let i=0;i<u8.length;i++) s+=String.fromCharCode(u8[i]);
    return btoa(s).replaceAll('+','-').replaceAll('/','_').replace(/=+$/,'');
  }

  // 最小纯 JS 二维码 SVG 生成器（Byte 模式 L 级，兼容本机 URL，无外网依赖）。
  function renderLocalQR(text){
    const specs=[[1,21,19,7,1,19,0,0,[]],[2,25,34,10,1,34,0,0,[6,18]],[3,29,55,15,1,55,0,0,[6,22]],[4,33,80,20,1,80,0,0,[6,26]],[5,37,108,26,1,108,0,0,[6,30]],[6,41,136,18,2,68,0,0,[6,34]],[7,45,156,20,2,78,0,0,[6,22,38]],[8,49,194,24,2,97,0,0,[6,24,42]],[9,53,232,30,2,116,0,0,[6,26,46]]];
    const raw=new TextEncoder().encode(text);
    const sp=specs.find(s=>raw.length<=Math.floor((s[2]*8-4-(s[0]>=10?16:8))/8));
    if(!sp) return;
    const [ver,sz,dataBytes,ecLen,g1c,g1d,g2c,g2d,align]=sp;
    const exp=new Uint8Array(512),log=new Uint8Array(256);
    for(let i=0,x=1;i<255;i++){exp[i]=x;log[x]=i;x<<=1;if(x>=256)x^=0x11d;}
    for(let i=255;i<512;i++) exp[i]=exp[i-255];
    const mul=(a,b)=>(a&&b)?exp[log[a]+log[b]]:0;
    const rs=(d,n)=>{
      const g=new Uint8Array(n+1);g[0]=1;
      for(let i=0;i<n;i++){const r=exp[i];for(let j=i+1;j>=1;j--)g[j]=g[j-1]^mul(g[j],r);g[0]=mul(g[0],r);}
      g.reverse();
      const rem=new Uint8Array(n);
      for(const by of d){const f=by^rem[0];rem.copyWithin(0,1);rem[n-1]=0;if(f)for(let i=0;i<n;i++)rem[i]^=mul(g[i+1],f);}
      return rem;
    };
    const bits=[];
    const put=(v,l)=>{for(let i=l-1;i>=0;i--)bits.push((v>>>i)&1);};
    put(4,4);put(raw.length,ver>=10?16:8);raw.forEach(b=>put(b,8));
    put(0,Math.min(4,dataBytes*8-bits.length));
    while(bits.length%8) bits.push(0);
    const cw=[];for(let i=0;i<bits.length;i+=8){let v=0;for(let j=0;j<8;j++)v=(v<<1)|bits[i+j];cw.push(v);}
    for(let i=0;cw.length<dataBytes;i++) cw.push(i%2?0x11:0xec);
    const dbs=[],ebs=[];let off=0;
    for(let i=0;i<g1c;i++){const b=cw.slice(off,off+g1d);dbs.push(b);ebs.push(rs(b,ecLen));off+=g1d;}
    for(let i=0;i<g2c;i++){const b=cw.slice(off,off+g2d);dbs.push(b);ebs.push(rs(b,ecLen));off+=g2d;}
    const st=[],md=Math.max(g1d,g2d);
    for(let i=0;i<md;i++)for(const b of dbs)if(i<b.length)st.push(b[i]);
    for(let i=0;i<ecLen;i++)for(const b of ebs)st.push(b[i]);
    const mod=Array.from({length:sz},()=>new Uint8Array(sz));
    const fn=Array.from({length:sz},()=>new Uint8Array(sz));
    const setF=(x,y,d)=>{if(x>=0&&y>=0&&x<sz&&y<sz){mod[y][x]=d?1:0;fn[y][x]=1;}};
    const fdr=(cx,cy)=>{for(let dy=-4;dy<=4;dy++)for(let dx=-4;dx<=4;dx++){const dist=Math.max(Math.abs(dx),Math.abs(dy));setF(cx+dx,cy+dy,dist!==2&&dist!==4);}};
    fdr(3,3);fdr(sz-4,3);fdr(3,sz-4);
    for(let i=0;i<sz;i++){if(!fn[6][i])setF(i,6,i%2===0);if(!fn[i][6])setF(6,i,i%2===0);}
    for(const ay of align)for(const ax of align){if(fn[ay][ax])continue;for(let dy=-2;dy<=2;dy++)for(let dx=-2;dx<=2;dx++)setF(ax+dx,ay+dy,Math.max(Math.abs(dx),Math.abs(dy))!==1);}
    for(let i=0;i<9;i++)if(i!==6){setF(8,i,0);setF(i,8,0);}
    for(let i=0;i<8;i++){setF(sz-1-i,8,0);setF(8,sz-1-i,0);}
    setF(8,sz-8,1);
    if(ver>=7){let r=ver;for(let i=0;i<12;i++)r=(r<<1)^(((r>>>11)&1)*0x1f25);const vb=(ver<<12)|r;for(let i=0;i<18;i++){const bt=(vb>>>i)&1,a=sz-11+i%3,b=Math.floor(i/3);setF(a,b,bt);setF(b,a,bt);}}
    let bi=0;const tot=st.length*8;
    for(let rt=sz-1;rt>=1;rt-=2){if(rt===6)rt=5;for(let v=0;v<sz;v++)for(let j=0;j<2;j++){const x=rt-j,y=((rt+1)&2)===0?sz-1-v:v;if(fn[y][x])continue;mod[y][x]=bi<tot?((st[bi>>>3]>>>(7-(bi&7)))&1):0;bi++;}}
    // 掩码 0 写格式位（EC=L: 01, mask=0 => 0x77c4）
    const fb=0x77c4;
    for(let y=0;y<sz;y++)for(let x=0;x<sz;x++)if(!fn[y][x]&&((x+y)%2===0))mod[y][x]^=1;
    for(let i=0;i<=5;i++)mod[i][8]=(fb>>>i)&1;
    mod[7][8]=(fb>>>6)&1;mod[8][8]=(fb>>>7)&1;mod[8][7]=(fb>>>8)&1;
    for(let i=9;i<15;i++)mod[8][14-i]=(fb>>>i)&1;
    for(let i=0;i<8;i++)mod[8][sz-1-i]=(fb>>>i)&1;
    for(let i=8;i<15;i++)mod[sz-15+i][8]=(fb>>>i)&1;
    mod[sz-8][8]=1;
    const q=3,dim=sz+q*2;
    let d='';for(let y=0;y<sz;y++)for(let x=0;x<sz;x++)if(mod[y][x])d+='M'+(x+q)+','+(y+q)+'h1v1h-1z';
    document.getElementById('qr-box').innerHTML='<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 '+dim+' '+dim+'" shape-rendering="crispEdges"><rect width="'+dim+'" height="'+dim+'" fill="#FFFDF9"/><path fill="#221E17" d="'+d+'"/></svg>';
  }
  renderLocalQR(href);

  // /join 页只在前端派生信箱 ID 探测状态，绝不将 #secret 原文发给服务器。
  if (isJoin && location.hash.length > 1) {
    const secret = location.hash.slice(1);
    const box = b64url(sha256Bytes('seqpoint-join-v1\n' + secret));
    fetch('/v1/pair/' + encodeURIComponent(box) + '/status', {cache:'no-store'})
      .then(async res => {
        const pill = document.getElementById('live-pill');
        if (res.status === 404) {
          document.getElementById('expired-banner').hidden = false;
          pill.className = 'pill danger';
          pill.textContent = '信箱已失效';
          pill.hidden = false;
          return;
        }
        if (res.ok) {
          const data = await res.json();
          const updateTimer = () => {
            const left = Math.max(0, Math.floor(data.expires - Date.now()/1000));
            if (left === 0) {
              document.getElementById('expired-banner').hidden = false;
              pill.className = 'pill danger';
              pill.textContent = '已过期';
              pill.hidden = false;
              return false;
            }
            const m = Math.floor(left/60), s = String(left%60).padStart(2,'0');
            pill.className = 'pill ok';
            pill.textContent = '可用 · 剩余 ' + m + ':' + s;
            pill.hidden = false;
            return true;
          };
          if (updateTimer()) {
            const id = setInterval(() => { if (!updateTimer()) clearInterval(id); }, 1000);
          }
        }
      }).catch(()=>{});
  }

  function setStatus(text, isErr){
    const el = document.getElementById('copy-status');
    el.textContent = text;
    el.className = isErr ? 'status err' : 'status';
  }
  window.copyInvite = async function(){
    if (navigator.clipboard && window.isSecureContext) {
      try {
        await navigator.clipboard.writeText(href);
        setStatus('已复制完整链接，可直接粘贴到序点', false);
        return true;
      } catch(_) {}
    }
    try {
      input.focus();
      input.select();
      input.setSelectionRange(0, href.length);
      if (document.execCommand && document.execCommand('copy')) {
        setStatus('已复制完整链接，可直接粘贴到序点', false);
        return true;
      }
    } catch(_) {}
    input.select();
    setStatus('浏览器限制了自动复制，请长按或按 Ctrl+C 复制上方选中文本', true);
    return false;
  };

  const launch = document.getElementById('launch');
  if (/Android/i.test(navigator.userAgent)) {
    const payload = b64url(new TextEncoder().encode(href));
    const fallback = encodeURIComponent(href);
    launch.href = 'intent://open/invite?open=' + payload + '#Intent;scheme=seqpoint;package=com.seqpoint.app;S.browser_fallback_url=' + fallback + ';end';
    launch.textContent = '在 Android 序点中打开';
  } else {
    launch.href = 'seqpoint-gateway://open/paste';
    launch.textContent = '打开序点客户端';
    // 解耦复制与唤起：即使 HTTP 环境下自动复制被拦截，也照常尝试打开客户端。
    launch.onclick = async function(e){
      e.preventDefault();
      await window.copyInvite();
      location.href = launch.href;
    };
  }
})();
</script>
</body>
</html>`))

func (g *gateway) serveInvitePage(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Referrer-Policy", "no-referrer")
	isJoin := r.URL.Path == "/join"
	data := map[string]any{
		"Origin":        g.origin,
		"IsJoin":        isJoin,
		"Title":         "首台设备开通邀请",
		"Description":   "用此邀请为你开通一个端到端加密的独立同步资料库。完成后，其他设备直接从已连接设备「添加设备」即可。",
		"ValidityBadge": "默认 7 天内有效",
		"PurposeBadge":  "单次开通资料库",
		"StepThree":     "首台设备连接后，后续手机或电脑在已连接设备的「添加设备」中扫码或粘贴加入链接即可，无需再次申请邀请。",
	}
	if isJoin {
		data["Title"] = "新设备加入链接"
		data["Description"] = "来自你已连接设备的一次性加密配对链接。网关仅通过临时信箱转交加密握手消息，看不到资料库密钥。"
		data["ValidityBadge"] = "10 分钟内有效"
		data["PurposeBadge"] = "单次加入 · 临时信箱"
		data["StepThree"] = "回到原设备的「添加设备」页面保持打开，直到双方显示已完成网关登记。"
	}
	if err := inviteLandingTemplate.Execute(w, data); err != nil {
		// 响应头已写出时仅忽略客户端断开引起的写入错误。
		_ = strings.TrimSpace(err.Error())
	}
}
