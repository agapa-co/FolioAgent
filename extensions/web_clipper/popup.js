function slugify(input) {
  return (input || "web-clip")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 72) || "web-clip";
}

function escapeYaml(str) {
  return String(str || "").replace(/\\/g, "\\\\").replace(/"/g, '\\"');
}

function buildMarkdown(clip, tags) {
  const lines = [
    "---",
    `title: "${escapeYaml(clip.title)}"`,
    `url: "${escapeYaml(clip.url)}"`,
    `clipped_at: "${clip.clippedAt}"`,
  ];
  if (tags.length > 0) {
    lines.push("tags:");
    tags.forEach((t) => lines.push(`  - "${escapeYaml(t)}"`));
  }
  lines.push("---", "", `# ${clip.title}`, "", `> Source: ${clip.url}`, "", clip.markdownBody, "");
  return lines.join("\n");
}

function buildSanitizedHtml(clip, tags) {
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="folio-source-url" content="${clip.url.replace(/"/g, "&quot;")}">
<meta name="folio-clipped-at" content="${clip.clippedAt}">
<meta name="folio-tags" content="${tags.join(", ").replace(/"/g, "&quot;")}">
<title>${clip.title.replace(/</g, "&lt;")}</title>
</head>
<body>
<h1>${clip.title.replace(/</g, "&lt;")}</h1>
${clip.sanitizedHtmlBody}
</body>
</html>`;
}

document.getElementById("clipBtn").addEventListener("click", async () => {
  const statusEl = document.getElementById("status");
  statusEl.textContent = "Extracting article locally...";

  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (!tab || !tab.id) {
    statusEl.textContent = "No active tab available.";
    return;
  }

  const [{ result: clip }] = await chrome.scripting.executeScript({
    target: { tabId: tab.id },
    files: ["content_readability.js"],
  });

  const tags = document
    .getElementById("tags")
    .value.split(",")
    .map((s) => s.trim())
    .filter(Boolean);
  const format = document.getElementById("format").value;
  const subfolder = (document.getElementById("subfolder").value || "FolioAgent-Clips").replace(/[.\\/]+/g, "_");
  const datePrefix = clip.clippedAt.slice(0, 10);
  const fileName = `${subfolder}/${datePrefix}_${slugify(clip.title)}.${format}`;
  const content = format === "html" ? buildSanitizedHtml(clip, tags) : buildMarkdown(clip, tags);
  const mime = format === "html" ? "text/html;charset=utf-8" : "text/markdown;charset=utf-8";

  chrome.runtime.sendMessage({ type: "SAVE_CLIP", fileName, content, mime }, (resp) => {
    if (resp && resp.ok) {
      statusEl.textContent = `Saved offline: ${fileName}`;
    } else {
      statusEl.textContent = `Failed to save clip: ${resp?.error || "unknown error"}`;
    }
  });
});
