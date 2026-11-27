import Foundation

/// Trusted client-world code. The email's own JavaScript remains disabled.
public enum EmailDarkAppearance {
    public static let script = #"""
    (() => {
      if (window.averagehumanSetDark) return;
      let saved = null, enabled = false;
      const base = [35,35,35], white = [255,255,255];
      const parsedColors = new Map();
      const parse = value => {
        if(parsedColors.has(value)) return parsedColors.get(value);
        const m = value.match(/^rgba?\(([^)]+)\)$/);
        if (!m) return null;
        const n = m[1].split(/[,\s/]+/).filter(Boolean).map(Number);
        const result=n.length >= 3 && n.every(Number.isFinite) ? [n[0],n[1],n[2],n.length > 3 ? n[3] : 1] : null;
        parsedColors.set(value,result);return result;
      };
      const lum = c => c.slice(0,3).map(v => { v /= 255; return v <= .04045 ? v/12.92 : Math.pow((v+.055)/1.055,2.4); }).reduce((s,v,i)=>s+v*[.2126,.7152,.0722][i],0);
      const contrast = (a,b) => (Math.max(lum(a),lum(b))+.05)/(Math.min(lum(a),lum(b))+.05);
      const css = c => `rgb(${c.slice(0,3).map(Math.round).join(',')})`;
      const neutral = c => Math.max(...c.slice(0,3))-Math.min(...c.slice(0,3)) < 35;
      const blend = (a,b) => a.slice(0,3).map((v,i)=>v*a[3]+b[i]*(1-a[3]));
      // Color transforms adapted from Dark Reader 4.9.134 (MIT). See Resources/DarkReader-LICENSE.txt.
      // Only pure color math is embedded: no observers, image downloads or browser extension engine.
      const scale=(x,a,b,c,d)=>(x-a)*(d-c)/(b-a)+c;
      const rgbToHSL=c=>{
        const [r,g,b]=c.map(v=>v/255), max=Math.max(r,g,b), min=Math.min(r,g,b), d=max-min, l=(max+min)/2;
        if(!d) return {h:0,s:0,l,a:1};
        const h=(max===r ? (g-b)/d+(g<b?6:0) : max===g ? (b-r)/d+2 : (r-g)/d+4)*60;
        return {h,s:d/(1-Math.abs(2*l-1)),l,a:1};
      };
      const hslToRGB=({h,s,l})=>{
        const a=s*Math.min(l,1-l);
        return [0,8,4].map(n=>{const k=(n+h/30)%12;return 255*(l-a*Math.max(-1,Math.min(k-3,9-k,1)));});
      };
      const memo=(fn)=>{const cache=new Map();return (...args)=>{const key=args.map(x=>x.join(',')).join('|');if(cache.has(key))return cache.get(key);const value=fn(...args);cache.set(key,value);return value;};};
    const MAX_BG_LIGHTNESS = 0.4;
    function modifyBgHSL({h, s, l, a}, pole) {
        const isDark = l < 0.5;
        const isBlue = h > 200 && h < 280;
        const isNeutral = s < 0.12 || (l > 0.8 && isBlue);
        if (isDark) {
            const lx = scale(l, 0, 0.5, 0, MAX_BG_LIGHTNESS);
            if (isNeutral) {
                const hx = pole.h;
                const sx = pole.s;
                return {h: hx, s: sx, l: lx, a};
            }
            return {h, s, l: lx, a};
        }
        let lx = scale(l, 0.5, 1, MAX_BG_LIGHTNESS, pole.l);
        if (isNeutral) {
            const hx = pole.h;
            const sx = pole.s;
            return {h: hx, s: sx, l: lx, a};
        }
        let hx = h;
        const isYellow = h > 60 && h < 180;
        if (isYellow) {
            const isCloserToGreen = h > 120;
            if (isCloserToGreen) {
                hx = scale(h, 120, 180, 135, 180);
            } else {
                hx = scale(h, 60, 120, 60, 105);
            }
        }
        if (hx > 40 && hx < 80) {
            lx *= 0.75;
        }
        return {h: hx, s, l: lx, a};
    }
    const MIN_FG_LIGHTNESS = 0.55;
    function modifyBlueFgHue(hue) {
        return scale(hue, 205, 245, 205, 220);
    }
    function modifyFgHSL({h, s, l, a}, pole) {
        const isLight = l > 0.5;
        const isNeutral = l < 0.2 || s < 0.24;
        const isBlue = !isNeutral && h > 205 && h < 245;
        if (isLight) {
            const lx = scale(l, 0.5, 1, MIN_FG_LIGHTNESS, pole.l);
            if (isNeutral) {
                const hx = pole.h;
                const sx = pole.s;
                return {h: hx, s: sx, l: lx, a};
            }
            let hx = h;
            if (isBlue) {
                hx = modifyBlueFgHue(h);
            }
            return {h: hx, s, l: lx, a};
        }
        if (isNeutral) {
            const hx = pole.h;
            const sx = pole.s;
            const lx = scale(l, 0, 0.5, pole.l, MIN_FG_LIGHTNESS);
            return {h: hx, s: sx, l: lx, a};
        }
        let hx = h;
        let lx;
        if (isBlue) {
            hx = modifyBlueFgHue(h);
            lx = scale(l, 0, 0.5, pole.l, Math.min(1, MIN_FG_LIGHTNESS + 0.05));
        } else {
            lx = scale(l, 0, 0.5, pole.l, MIN_FG_LIGHTNESS);
        }
        return {h: hx, s, l: lx, a};
    }
      const background = memo(c => {
        // Already-dark designs retain their background; light panels use hue-aware mapping.
        if (lum(c) < .16) return c;
        return hslToRGB(modifyBgHSL(rgbToHSL(c), {h:0,s:0,l:35/255}));
      });
      const foreground = memo((c,bg) => {
        if (contrast(c,bg) >= 4.5) return c;
        let result=hslToRGB(modifyFgHSL(rgbToHSL(c), {h:0,s:0,l:230/255}));
        if(contrast(result,bg)>=4.5) return result;
        for(let i=1;i<=20;i++) {
          const adjusted=result.map(v=>v+(255-v)*i/20);
          if(contrast(adjusted,bg)>=4.5) return adjusted;
        }
        return [255,255,255];
      });
      const gradient = value => {
        // Computed gradients have normalized rgb colors. Never touch image URLs or unknown color syntax.
        if(!value.includes('gradient(') || /url\(|color\(|lab\(|lch\(/i.test(value)) return null;
        let found=false;
        const result=value.replace(/rgba?\([^)]+\)/g, token=>{
          const c=parse(token);if(!c)return token;found=true;
          const mapped=background(c.slice(0,3));
          return `rgba(${mapped.map(Math.round).join(',')},${c[3]})`;
        });
        return found ? result : null;
      };
      window.averagehumanRefreshDark = () => {
        const wasEnabled=enabled;
        if(wasEnabled) window.averagehumanSetDark(false);
        saved=null;
        if(wasEnabled) window.averagehumanSetDark(true);
      };
      window.averagehumanSetDark = requested => {
        requested=!!requested;
        if(requested===enabled) return;
        if(!requested) {
          for(const item of saved || []) for(const [key,value,priority] of item.original) {
            if(value) item.node.style.setProperty(key,value,priority); else item.node.style.removeProperty(key);
          }
          enabled=false;
          window.averagehumanReportHeight?.();
          return;
        }
        if(!saved) {
          const nodes=[document.documentElement];
          // Folded history may dwarf the current reply. Skip its entire subtree until opened.
          const walker=document.createTreeWalker(document.body,NodeFilter.SHOW_ELEMENT,{
            acceptNode: node => window.averagehumanFoldedQuotes?.has(node)
              ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT
          });
          nodes.push(document.body);
          for(let node=walker.nextNode();node;node=walker.nextNode()) nodes.push(node);
          // Read all computed styles before any writes, avoiding repeated style/layout flushes.
          const snapshots=nodes.map(node=>{
            const s=getComputedStyle(node);
            return {node,bg:parse(s.backgroundColor),fg:parse(s.color),borders:['top','right','bottom','left'].map(edge=>[edge,parse(s.getPropertyValue('border-'+edge+'-color'))]),image:s.backgroundImage,
              original:[],oldBg:white,newBg:base,preserve:false,changes:[]};
          });
          const byNode=new Map();
          for(const item of snapshots) {
            const {node}=item, parent=byNode.get(node.parentElement);
            const inheritedOld=parent?.oldBg || white, inheritedNew=parent?.newBg || base;
            item.oldBg=item.bg ? blend(item.bg,inheritedOld) : inheritedOld;
            item.gradient=gradient(item.image);
            item.preserve=!!parent?.preserve || (item.image!=='none' && !item.gradient) || node.namespaceURI!=='http://www.w3.org/1999/xhtml';
            item.newBg=item.preserve ? item.oldBg : (item.bg && item.bg[3]>0 ? background(item.oldBg) : inheritedNew);
            if(item.preserve && !parent?.preserve) {
              item.changes.push(['background-color',css(item.oldBg)]);
              if(item.fg) item.changes.push(['color',css(item.fg)],['-webkit-text-fill-color',css(item.fg)]);
            }
            if(!item.preserve) {
              if(item.gradient) item.changes.push(['background-image',item.gradient]);
              if(node===document.documentElement || node===document.body || (item.bg && item.bg[3]>0)) item.changes.push(['background-color',css(item.newBg)]);
              if(item.fg && item.fg[3]>0) {
                const color=css(foreground(blend(item.fg,item.oldBg),item.newBg));
                item.changes.push(['color',color],['-webkit-text-fill-color',color]);
              }
              for(const [edge,border] of item.borders) if(border && border[3]>0 && neutral(border) && lum(border)>.35) item.changes.push(['border-'+edge+'-color','rgb(76,76,76)']);
              // Raster pixels are never inverted. A light backing preserves transparent dark logos.
              if(node.tagName==='IMG' && lum(inheritedOld)>.5) {
                item.imageBacking=css(inheritedOld);
                if(node.complete && node.naturalWidth>0) item.changes.push(['background-color',item.imageBacking]);
              }
            }
            byNode.set(node,item);
          }
          // Retain only reversible changes, not every computed-style snapshot.
          saved=snapshots.filter(item=>item.changes.length).map(({node,changes,imageBacking})=>({node,changes,imageBacking,original:[]}));
          parsedColors.clear();
          for(const item of saved) {
            item.original=item.changes.map(([key])=>[key,item.node.style.getPropertyValue(key),item.node.style.getPropertyPriority(key)]);
            if(item.imageBacking && !(item.node.complete && item.node.naturalWidth>0)) item.node.addEventListener('load',()=>{
              if(!item.node.naturalWidth)return;
              const key='background-color', existing=item.changes.find(change=>change[0]===key);
              if(existing) existing[1]=item.imageBacking;
              else {
                item.original.push([key,item.node.style.getPropertyValue(key),item.node.style.getPropertyPriority(key)]);
                item.changes.push([key,item.imageBacking]);
              }
              if(enabled)item.node.style.setProperty(key,item.imageBacking,'important');
            },{once:true});
          }
        }
        for(const item of saved) for(const [key,value] of item.changes) item.node.style.setProperty(key,value,'important');
        enabled=true;
        window.averagehumanReportHeight?.();
      };
    })();
    """#
}
