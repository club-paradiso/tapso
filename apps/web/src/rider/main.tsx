import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { App } from "./App.tsx";
import { AppProvider, applyAppearance, createServices } from "./app/context.tsx";
import "./styles/rider.css";

// The saved appearance, before the first render, so a dark choice never flashes light.
try {
  const saved = JSON.parse(localStorage.getItem("tapso.rider.settings.v1") ?? "null") as { appearance?: string } | null;
  if (saved?.appearance === "light" || saved?.appearance === "dark") applyAppearance(saved.appearance);
} catch {
  // storage unavailable: the system appearance applies
}

const services = createServices();
// The catalog request leaves before the first render: search is the first thing most riders do.
void services.catalog.load();

createRoot(document.getElementById("rider-root")!).render(
  <StrictMode>
    <AppProvider services={services}>
      <App />
    </AppProvider>
  </StrictMode>,
);

// Pretendard after the first render: text shows at once in the system font and swaps when it arrives.
requestAnimationFrame(() => {
  const link = document.createElement("link");
  link.rel = "stylesheet";
  link.crossOrigin = "anonymous";
  link.href = "https://cdn.jsdelivr.net/npm/pretendard@1.3.9/dist/web/variable/pretendardvariable-dynamic-subset.min.css";
  document.head.appendChild(link);
});
