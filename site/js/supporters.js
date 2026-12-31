export async function initSupporters() {
  const root = document.querySelector("#supporters");
  if (!root) return;
  try {
    const response = await fetch("assets/supporters.json", { cache: "no-store" });
    if (!response.ok) return;
    const supporters = await response.json();
    if (!Array.isArray(supporters) || supporters.length === 0) return;
    const list = root.querySelector(".support-thanks-list");
    list.replaceChildren(...supporters.map((entry) => {
      const item = document.createElement("li");
      if (typeof entry === "string") {
        item.textContent = entry;
        return item;
      }
      const name = entry?.name ?? "";
      if (!name) return item;
      if (entry.url) {
        const link = document.createElement("a");
        link.href = entry.url;
        link.target = "_blank";
        link.rel = "noopener";
        link.textContent = name;
        item.append(link);
      } else {
        item.textContent = name;
      }
      return item;
    }).filter((item) => item.textContent));
    if (list.children.length === 0) return;
    root.hidden = false;
  } catch {
    /* 支持者名单加载失败时保持隐藏，不影响页面其余部分 */
  }
}
