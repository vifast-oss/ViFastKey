// Lịch sử thay đổi theo từng nền tảng.
// Dữ liệu sinh từ CHANGELOG.md bằng web/tools/gen-changelog.py -> changelog.json.
// Khối <details data-platform="..."> mặc định đóng; ai cần thì mở.

const esc = (value) =>
  String(value).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

// Markdown tối thiểu: `code`, **đậm**, [chữ](https://...)
function inline(text) {
  return esc(text)
    .replace(/`([^`]+)`/g, "<code>$1</code>")
    .replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>")
    .replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, '<a href="$2" target="_blank" rel="noopener">$1</a>');
}

function sectionApplies(platforms, platform) {
  return platforms.includes("all") || platforms.includes(platform);
}

function renderVersion(version, platform) {
  const sections = version.sections.filter((section) => sectionApplies(section.platforms, platform));
  if (!sections.length) return "";
  const label = version.version === "Chưa phát hành" ? "Sắp phát hành" : version.version;
  const meta = version.date ? ` · ${esc(version.date)}` : "";
  const body = sections
    .map((section) => {
      const items = section.bullets.map((text) => `<li>${inline(text)}</li>`).join("");
      const more = section.more ? `<li class="history-more">… và ${section.more} mục khác trong CHANGELOG</li>` : "";
      return `<p class="history-section">${esc(section.name)}</p><ul>${items}${more}</ul>`;
    })
    .join("");
  return `<div class="history-version"><h4>${esc(label)}${meta}</h4>${body}</div>`;
}

async function loadHistory() {
  let data;
  try {
    const response = await fetch("/changelog.json", { headers: { accept: "application/json" } });
    if (!response.ok) throw new Error(String(response.status));
    data = await response.json();
  } catch {
    document.querySelectorAll("details.history").forEach((node) => {
      node.hidden = true;
    });
    return;
  }
  const versions = Array.isArray(data?.versions) ? data.versions : [];
  for (const node of document.querySelectorAll("details.history")) {
    const platform = node.dataset.platform || "";
    const body = node.querySelector(".history-body");
    const html = versions.map((version) => renderVersion(version, platform)).join("");
    if (!html) {
      node.hidden = true;
      continue;
    }
    body.innerHTML = html;
    const count = node.querySelector(".history-count");
    if (count) count.textContent = `${versions.length} phiên bản`;
  }
}

loadHistory();
