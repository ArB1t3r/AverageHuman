/// Trusted reader script: folds quoted history without copying the message DOM.
public enum EmailQuoteFolding {
    public static let script = """
    (() => {
      if (document.querySelector('[data-averagehuman-quote-toggle]')) return;
      const sel = '.gmail_quote, .gmail_quote_container, blockquote[type="cite"], .yahoo_quoted, .protonmail_quote, .moz-cite-prefix + blockquote, .averagehuman-quote';
      let nodes = [...document.querySelectorAll(sel)].filter(q => !q.parentElement || !q.parentElement.closest(sel));
      // Unclassified blockquotes are only history when a reply attribution precedes them.
      const attribution = n => n && /^(On[\\s\\S]{1,500}wrote:|Le[\\s\\S]{1,500}écrit[ :]*|在[\\s\\S]{1,500}写道[：:]|Am[\\s\\S]{1,500}schrieb[\\s\\S]*:)$/i.test(n.textContent.trim());
      for (const quote of document.querySelectorAll('blockquote')) {
        if (attribution(quote.previousElementSibling)) nodes.push(quote.previousElementSibling, quote);
      }
      for (const quote of [...nodes]) {
        if (attribution(quote.previousElementSibling)) nodes.push(quote.previousElementSibling);
      }
      // Some help desks and Outlook versions flatten history into ordinary paragraphs.
      // Require an email-bearing reply attribution or a complete mail-header block.
      const headers = [...document.querySelectorAll('p, div')].filter(n => {
        if (n.closest(sel)) return false;
        const t = n.textContent.trim();
        return t.length < 1200 && ((attribution(n) && /@/.test(t)) ||
          /^From:[\\s\\S]+(?:Sent:|Date:)[\\s\\S]+To:[\\s\\S]+Subject:/i.test(t));
      });
      const header = headers.find(n => !headers.some(other => other !== n && other.contains(n)));
      if (header && document.body) {
        const range = document.createRange();
        range.setStartBefore(header);
        range.setEnd(document.body, document.body.childNodes.length);
        const history = document.createElement('div');
        history.className = 'averagehuman-quote';
        history.appendChild(range.extractContents());
        range.insertNode(history);
        nodes = [...document.querySelectorAll(sel)].filter(q => !q.parentElement?.closest(sel));
      }
      // Outlook puts the quote after a marker, as siblings rather than inside one element.
      for (const marker of document.querySelectorAll('#appendonsend, #divRplyFwdMsg')) {
        let start = marker;
        if (marker.id === 'divRplyFwdMsg' && marker.previousElementSibling && marker.previousElementSibling.tagName === 'HR') start = marker.previousElementSibling;
        for (let n = start; n; n = n.nextElementSibling) nodes.push(n);
      }
      nodes = [...new Set(nodes)].filter(n => !nodes.some(o => o !== n && o.contains(n)));
      if (!nodes.length || !document.body) return;
      // Walk only the new text, skipping whole quote subtrees. Do not clone a long HTML thread.
      const excluded = new Set(nodes);
      const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, {
        acceptNode(node) {
          if (excluded.has(node)) return NodeFilter.FILTER_REJECT;
          return node.nodeType === Node.TEXT_NODE ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP;
        }
      });
      const text = [];
      for (let node = walker.nextNode(); node; node = walker.nextNode()) text.push(node.textContent);
      const own = text.join('').replace(/\\s+/g, ' ').trim();
      if (!own || /forwarded message/i.test(own)) return;
      window.averagehumanFoldedQuotes = new Set(nodes);
      const displays = nodes.map(n => [n.style.getPropertyValue('display'), n.style.getPropertyPriority('display')]);
      for (const n of nodes) n.style.setProperty('display', 'none', 'important');
      const more = document.createElement('button');
      more.type = 'button';
      more.setAttribute('data-averagehuman-quote-toggle', '');
      more.setAttribute('aria-label', 'Show quoted text');
      more.setAttribute('aria-expanded', 'false');
      more.textContent = '•••';
      more.title = 'Show quoted text';
      more.setAttribute('style', 'all: initial; display: inline-block; margin: 10px 0 4px; padding: 0 9px; height: 16px; line-height: 13px; border-radius: 8px; background: rgba(128,128,128,.18); color: rgba(90,90,90,.95); font: 700 11px -apple-system; letter-spacing: 1px; cursor: pointer;');
      let open = false;
      more.addEventListener('click', () => {
        open = !open;
        nodes.forEach((n, i) => {
          if (!open) n.style.setProperty('display', 'none', 'important');
          else if (displays[i][0]) n.style.setProperty('display', ...displays[i]);
          else n.style.removeProperty('display');
        });
        window.averagehumanFoldedQuotes = open ? new Set() : new Set(nodes);
        window.averagehumanRefreshDark?.();
        more.title = open ? 'Hide quoted text' : 'Show quoted text';
        more.setAttribute('aria-label', more.title);
        more.setAttribute('aria-expanded', String(open));
        if (window.averagehumanReportHeight) window.averagehumanReportHeight();
      });
      nodes[0].parentNode.insertBefore(more, nodes[0]);
      // In quirks mode the page doesn't resize when content shrinks, so nothing else would notice.
      if (window.averagehumanReportHeight) window.averagehumanReportHeight();
    })();
    """

}
