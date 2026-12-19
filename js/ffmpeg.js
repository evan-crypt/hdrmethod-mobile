// FFmpeg.wasm loader.
//
// The multithreaded core is used only when the page is cross-origin isolated
// and the device can spare its fixed 1 GiB shared memory; otherwise (in-app
// browsers, iOS, private windows, low-memory phones) the single-threaded core
// is used. If the multithreaded core fails to start, it falls back
// automatically. The @ffmpeg/ffmpeg wrapper is served from this site; only the
// large core files come from a CDN, with a second CDN as backup.

import { FFmpeg } from "./vendor/ffmpeg/index.js";
import { IN_APP } from "./native.js";

const CORE_VERSION = "0.12.10";
// The apps bundle the core files, so they try the local copy first.
const CDN_BASES = [
  ...(IN_APP ? [new URL("./vendor/core", import.meta.url).href] : []),
  "https://cdn.jsdelivr.net/npm",
  "https://unpkg.com",
];
const CORE_FILES = {
  mt: [
    { name: "ffmpeg-core.js", type: "text/javascript" },
    { name: "ffmpeg-core.wasm", type: "application/wasm" },
    { name: "ffmpeg-core.worker.js", type: "text/javascript" },
  ],
  st: [
    { name: "ffmpeg-core.js", type: "text/javascript" },
    { name: "ffmpeg-core.wasm", type: "application/wasm" },
  ],
};
const APPROXIMATE_CORE_BYTES = 33 * 1024 * 1024;

let ffmpegInstance = null;
let activeMode = null;
let loadingPromise = null;
let loadingVersion = 0;
let multithreadFailed = false;

export class FFmpegCanceledError extends Error {
  constructor() {
    super("FFmpeg loading was canceled.");
    this.name = "ConversionCanceledError";
  }
}

export class EncoderUnavailableError extends Error {
  constructor(message) {
    super(message);
    this.name = "EncoderUnavailableError";
  }
}

// libx265 always starts worker threads, so it only runs in the multithreaded
// core; in the single-threaded core it hangs forever. The single-threaded core
// is still fine for probing files.
export function canUseMultithreadCore() {
  return !multithreadFailed
    && (globalThis.crossOriginIsolated === true || IN_APP)
    && typeof SharedArrayBuffer !== "undefined";
}

export function getFFmpegMode() {
  return activeMode;
}

async function fetchAsBlobURL(pkg, name, type, onBytes) {
  let lastError = null;
  for (const base of CDN_BASES) {
    try {
      const local = base.startsWith(location.origin);
      const url = local ? `${base}/${pkg}/${name}` : `${base}/@ffmpeg/${pkg}@${CORE_VERSION}/dist/esm/${name}`;
      const response = await fetch(url, local ? {} : { mode: "cors", credentials: "omit" });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      let blob;
      if (response.body && typeof response.body.getReader === "function") {
        const reader = response.body.getReader();
        const parts = [];
        for (;;) {
          const { done, value } = await reader.read();
          if (done) break;
          parts.push(value);
          onBytes(value.byteLength);
        }
        blob = new Blob(parts, { type });
      } else {
        const buffer = await response.arrayBuffer();
        onBytes(buffer.byteLength);
        blob = new Blob([buffer], { type });
      }
      return URL.createObjectURL(blob);
    } catch (error) {
      lastError = error;
      console.warn(`Could not download ${pkg}/${name} from ${base}.`, error);
    }
  }
  throw new Error(`Could not download the conversion engine (${lastError?.message || "network error"}).`);
}

async function loadCore(mode, version, onStatus) {
  const pkg = mode === "mt" ? "core-mt" : "core";
  const blobUrls = [];
  let downloaded = 0;
  let lastReport = 0;
  const report = (bytes) => {
    downloaded += bytes;
    const now = Date.now();
    if (now - lastReport < 250) return;
    lastReport = now;
    const megabytes = (downloaded / 1048576).toFixed(1);
    const percent = Math.min(99, Math.round((downloaded / APPROXIMATE_CORE_BYTES) * 100));
    onStatus?.(IN_APP
      ? `Loading the conversion engine (${percent}%)`
      : `Downloading the conversion engine (${megabytes} MB, ${percent}%). This happens once; later visits use the browser cache.`);
  };

  let ffmpeg = null;
  try {
    const urls = await Promise.all(CORE_FILES[mode].map(async (file) => {
      const url = await fetchAsBlobURL(pkg, file.name, file.type, report);
      blobUrls.push(url);
      return url;
    }));
    if (version !== loadingVersion) throw new FFmpegCanceledError();
    onStatus?.(mode === "mt"
      ? "Starting the multithreaded FFmpeg engine"
      : "Starting the FFmpeg engine (single-threaded compatibility mode)");
    ffmpeg = new FFmpeg();
    await ffmpeg.load({
      coreURL: urls[0],
      wasmURL: urls[1],
      ...(mode === "mt" ? { workerURL: urls[2] } : {}),
    });
    if (version !== loadingVersion) throw new FFmpegCanceledError();
    return ffmpeg;
  } catch (error) {
    try {
      ffmpeg?.terminate();
    } catch {
      // The worker may already be gone.
    }
    throw error;
  } finally {
    blobUrls.forEach((url) => URL.revokeObjectURL(url));
  }
}

const NO_ENCODER_MESSAGE =
  "This browser can't run the HDR encoder here: it blocks the multithreaded x265 encoder "
  + "(common in TikTok, Instagram and Discord in-app browsers and in private windows). "
  + "Open this page directly in Chrome, Edge or Safari and try again.";

export function getFFmpeg({ onStatus, requireMultithread = false } = {}) {
  if (requireMultithread && !canUseMultithreadCore() && activeMode !== "mt") {
    return Promise.reject(new EncoderUnavailableError(NO_ENCODER_MESSAGE));
  }
  if (ffmpegInstance?.loaded && (!requireMultithread || activeMode === "mt")) return Promise.resolve(ffmpegInstance);
  if (ffmpegInstance?.loaded) terminateFFmpeg();
  if (loadingPromise) {
    return requireMultithread
      ? loadingPromise.then((instance) => {
        if (activeMode !== "mt") throw new EncoderUnavailableError(NO_ENCODER_MESSAGE);
        return instance;
      })
      : loadingPromise;
  }

  const version = loadingVersion;
  const promise = (async () => {
    if (typeof Worker === "undefined" || typeof WebAssembly === "undefined") {
      throw new Error("This browser does not support Web Workers and WebAssembly, which local conversion needs.");
    }
    const modes = canUseMultithreadCore() ? ["mt", ...(requireMultithread ? [] : ["st"])] : ["st"];
    let lastError = null;
    for (const mode of modes) {
      try {
        const ffmpeg = await loadCore(mode, version, onStatus);
        if (version !== loadingVersion) {
          ffmpeg.terminate();
          throw new FFmpegCanceledError();
        }
        ffmpegInstance = ffmpeg;
        activeMode = mode;
        return ffmpeg;
      } catch (error) {
        if (error instanceof FFmpegCanceledError || version !== loadingVersion) throw new FFmpegCanceledError();
        lastError = error;
        if (mode === "mt") {
          multithreadFailed = true;
          console.warn("The multithreaded FFmpeg core could not start; using the single-threaded core.", error);
        }
      }
    }
    const message = String(lastError?.message || lastError || "unknown error");
    if (requireMultithread && !/download/i.test(message)) {
      throw new EncoderUnavailableError(
        "The CPU encoder could not start, usually because the browser could not reserve 1 GB of memory for it. "
        + `Close other tabs and try again, or use Chrome or Edge on a computer. (${message})`,
      );
    }
    throw new Error(`The conversion engine could not be loaded. Check your connection and try again. (${message})`);
  })();

  loadingPromise = promise;
  promise.then(
    () => { if (loadingPromise === promise) loadingPromise = null; },
    () => { if (loadingPromise === promise) loadingPromise = null; },
  );
  return promise;
}

export function terminateFFmpeg() {
  loadingVersion += 1;
  if (ffmpegInstance) {
    try {
      ffmpegInstance.terminate();
    } catch {
      // Already terminated.
    }
    ffmpegInstance = null;
  }
  activeMode = null;
  loadingPromise = null;
}

/** Makes `file` readable by FFmpeg without copying it into WebAssembly memory when possible. */
export async function mountInputFile(ffmpeg, file, inputName, maxCopyBytes) {
  const mountPoint = "/local-input";
  try {
    await ffmpeg.createDir(mountPoint).catch(() => {});
    const namedFile = new File([file], inputName, { type: file.type, lastModified: file.lastModified });
    if (await ffmpeg.mount("WORKERFS", { files: [namedFile] }, mountPoint)) {
      return { inputPath: `${mountPoint}/${inputName}`, mounted: true };
    }
  } catch (error) {
    console.warn("WorkerFS could not mount the source; falling back to an in-memory copy.", error);
  }
  if (file.size > maxCopyBytes) {
    throw new Error("This browser could not stream the file to FFmpeg, and it is too large to copy into memory. Try a smaller video.");
  }
  await ffmpeg.writeFile(inputName, new Uint8Array(await file.arrayBuffer()));
  return { inputPath: inputName, mounted: false };
}

export async function releaseInputFile(ffmpeg, input) {
  if (!input) return;
  if (input.mounted) {
    await ffmpeg.unmount("/local-input").catch(() => {});
    await ffmpeg.deleteDir("/local-input").catch(() => {});
  } else {
    await ffmpeg.deleteFile(input.inputPath).catch(() => {});
  }
}
