// 100% local in-browser Readability extractor for FolioAgent Web Clipper.
// Zero external network calls; strips scripts, styles, iframes, and event handlers.
(() => {
  function extractReadableContent() {
    const title = (document.title || "Untitled Clip").trim();
    const url = window.location.href;
    const clippedAt = new Date().toISOString();

    const root =
      document.querySelector("article") ||
      document.querySelector("main") ||
      document.querySelector('[role="main"]') ||
      document.body;

    const clone = root.cloneNode(true);
    clone
      .querySelectorAll("script, style, iframe, object, embed, noscript, nav, footer, aside, svg, form")
      .forEach((el) => el.remove());

    const markdownLines = [];
    const htmlBlocks = [];
    const blocks = clone.querySelectorAll("h1, h2, h3, h4, h5, h6, p, li, blockquote, pre");

    const seen = new Set();
    blocks.forEach((el) => {
      const text = (el.innerText || el.textContent || "").replace(/\s+/g, " ").trim();
      if (!text || seen.has(text)) return;
      seen.add(text);

      const tag = el.tagName.toLowerCase();
      if (tag.startsWith("h") && tag.length === 2) {
        const level = parseInt(tag[1], 10) || 2;
        markdownLines.push(`${"#".repeat(level)} ${text}`);
        htmlBlocks.push(`<${tag}>${escapeHtml(text)}</${tag}>`);
      } else if (tag === "li") {
        markdownLines.push(`- ${text}`);
        htmlBlocks.push(`<li>${escapeHtml(text)}</li>`);
      } else if (tag === "blockquote") {
        markdownLines.push(`> ${text}`);
        htmlBlocks.push(`<blockquote>${escapeHtml(text)}</blockquote>`);
      } else if (tag === "pre") {
        markdownLines.push("```\n" + (el.textContent || "").trim() + "\n```");
        htmlBlocks.push(`<pre>${escapeHtml((el.textContent || "").trim())}</pre>`);
      } else {
        markdownLines.push(text);
        htmlBlocks.push(`<p>${escapeHtml(text)}</p>`);
      }
    });

    if (markdownLines.length === 0) {
      const fallback = (clone.innerText || "").trim();
      if (fallback) {
        markdownLines.push(fallback);
        htmlBlocks.push(`<p>${escapeHtml(fallback)}</p>`);
      }
    }

    return {
      title,
      url,
      clippedAt,
      markdownBody: markdownLines.join("\n\n"),
      sanitizedHtmlBody: htmlBlocks.join("\n"),
    };
  }

  function escapeHtml(str) {
    return str
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  return extractReadableContent();
})();
