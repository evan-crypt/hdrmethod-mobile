// Starts the app immediately, then tries to enable cross-origin isolation in
// the background. Isolation is optional: it only lets the FFmpeg fallback use
// its multithreaded core. If the browser blocks service workers (in-app
// browsers, private windows), everything still works.

const RELOAD_KEY = "hdr-patcher-coi-reload";
const IN_APP = /HDRPatcherApp\//.test(navigator.userAgent);
if (IN_APP) document.documentElement.classList.add("in-app");

function withTimeout(promise, milliseconds) {
  let timer;
  return Promise.race([
    promise,
    new Promise((_, reject) => {
      timer = setTimeout(() => reject(new Error("Timed out while enabling cross-origin isolation.")), milliseconds);
    }),
  ]).finally(() => clearTimeout(timer));
}

function userHasStarted() {
  const fileRow = document.querySelector("#file-row");
  return Boolean(fileRow && !fileRow.classList.contains("hidden"));
}

function readReloadFlag() {
  try {
    return sessionStorage.getItem(RELOAD_KEY);
  } catch {
    return "done";
  }
}

function writeReloadFlag(value) {
  try {
    if (value === null) sessionStorage.removeItem(RELOAD_KEY);
    else sessionStorage.setItem(RELOAD_KEY, value);
    return true;
  } catch {
    return false;
  }
}

async function enableCrossOriginIsolation() {
  // The app shells send the isolation headers themselves.
  if (IN_APP) return;
  if (globalThis.crossOriginIsolated) {
    writeReloadFlag(null);
    return;
  }
  if (!("serviceWorker" in navigator) || !window.isSecureContext) return;

  try {
    await withTimeout(
      navigator.serviceWorker.register(new URL("../coi-serviceworker.js", import.meta.url), {
        scope: new URL("../", import.meta.url).pathname,
      }),
      10000,
    );
    await withTimeout(navigator.serviceWorker.ready, 10000);
    // Reload once so the page is served with isolation headers, but never
    // while the user is already working with a video, and never in a loop.
    if (!globalThis.crossOriginIsolated && readReloadFlag() !== "done" && !userHasStarted()) {
      if (writeReloadFlag("done")) location.reload();
    }
  } catch (error) {
    console.info("Cross-origin isolation is unavailable; the single-threaded encoder will be used if needed.", error);
  }
}

import("./app.js").catch((error) => {
  console.error("The application could not start.", error);
  const toast = document.querySelector("#toast");
  if (toast) {
    toast.textContent = "This browser is too old to run the converter. Update it or open the page in Chrome, Edge, Safari or Firefox.";
    toast.classList.remove("hidden");
  }
});

enableCrossOriginIsolation().catch(() => {});
