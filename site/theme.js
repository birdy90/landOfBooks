// The theme switch. The page follows the system unless the visitor has picked the other
// theme; only that choice is stored.
const meta = document.querySelector('meta[name="color-scheme"]');
const button = document.getElementById("theme");
const system = matchMedia("(prefers-color-scheme: dark)");

const systemScheme = () => (system.matches ? "dark" : "light");
const shownScheme = () => (meta.content === "light dark" ? systemScheme() : meta.content);

function show(stored) {
  meta.content = stored === "light" || stored === "dark" ? stored : "light dark";
  button.setAttribute("aria-pressed", String(shownScheme() === "dark"));
}

show(meta.content);
button.hidden = false;

button.addEventListener("click", () => {
  const target = shownScheme() === "dark" ? "light" : "dark";
  // Going back to the system's theme removes the choice, so the page follows it again.
  const stored = target === systemScheme() ? null : target;
  show(stored);
  try {
    if (stored) localStorage.setItem("color-scheme", stored);
    else localStorage.removeItem("color-scheme");
  } catch {
    // The choice lasts until the page is closed.
  }
});

system.addEventListener("change", () => show(meta.content));

// Another tab changed the choice.
addEventListener("storage", (event) => {
  if (event.key === "color-scheme") show(event.newValue);
});
