// Headless conversion engine driven by the native apps.

import { analyzeVideo } from "./video-analyzer.js";
import { processHDR10FFmpeg } from "./hdr-processor.js";
import { canUseMultithreadCore, terminateFFmpeg } from "./ffmpeg.js";
import { MAX_FFMPEG_INPUT_BYTES, getHDR10OutputDimensions, isCancelError } from "./hdr-common.js";
import { formatBytes, safeOutputBaseName } from "./utils.js";

const CHUNK = 4 * 1024 * 1024;
let file = null;
let metadata = null;
let generation = 0;
let controller = null;

function send(message) {
  if (globalThis.HDRBridge) return Promise.resolve(globalThis.HDRBridge.post(JSON.stringify(message)));
  return globalThis.webkit.messageHandlers.engine.postMessage(message);
}

function fail(error, gen) {
  if (gen !== generation || isCancelError(error)) return;
  console.error(error);
  send({ type: "error", text: error?.message || String(error) });
}

function toBase64(blob) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result).split(",", 2)[1] || "");
    reader.onerror = () => reject(reader.error || new Error("Could not read the video."));
    reader.readAsDataURL(blob);
  });
}

// Untagged SD/HD video is BT.709 by convention.
function color() {
  const depth = metadata.bitDepth ? `${metadata.bitDepth}-bit` : "8-bit";
  return `BT.709 (untagged) · ${depth}`;
}

function describe() {
  const d = metadata.display;
  const dimensionsOk = Number.isFinite(metadata.width) && metadata.width >= 16
    && Number.isFinite(metadata.height) && metadata.height >= 16;
  const out = dimensionsOk ? getHDR10OutputDimensions(metadata) : null;
  return {
    type: "metadata",
    rows: [
      ["Resolution", d.resolution],
      ["Frame rate", d.fps],
      ["Duration", d.duration],
      ["Codec", d.codec],
      ["Bitrate", d.bitrate],
      ["Color", metadata.colorMetadataInferred ? color() : d.color],
      ["Pixel format", d.pixfmt],
      ["Audio", d.audio],
    ],
    sdr: Boolean(metadata.isSDR),
    dimensionsOk,
    encoder: canUseMultithreadCore(),
    output: out ? `${out.width} × ${out.height}` : "",
    downscaled: Boolean(out?.downscaled),
  };
}

async function open(name) {
  cancelWork();
  const gen = ++generation;
  file = null;
  metadata = null;
  try {
    const response = await fetch(`./input/${encodeURIComponent(name)}?t=${Date.now()}`);
    if (!response.ok) throw new Error("The video could not be read.");
    const blob = await response.blob();
    if (gen !== generation) return;
    if (!blob.size) throw new Error("This video file is empty.");
    if (blob.size > MAX_FFMPEG_INPUT_BYTES) throw new Error("This video is larger than 1 GB. Try a shorter or smaller one.");
    file = new File([blob], name, { type: blob.type || "video/mp4" });
    metadata = await analyzeVideo(file, {
      onStatus: (text) => gen === generation && send({ type: "status", text }),
    });
    if (gen !== generation) return;
    send(describe());
  } catch (error) {
    fail(error, gen);
  }
}

async function convert(intensity, force) {
  if (!file || !metadata) return;
  cancelWork();
  const gen = ++generation;
  controller = new AbortController();
  let last = 0;
  try {
    const output = await processHDR10FFmpeg({
      file,
      metadata,
      intensity: Math.max(0, Math.min(100, Number(intensity) || 0)),
      forceColorMetadata: Boolean(force),
      signal: controller.signal,
      onStatus: (text) => gen === generation && send({ type: "status", text }),
      onProgress: ({ ratio }) => {
        if (gen !== generation || !(ratio >= 0 && ratio <= 1)) return;
        const now = Date.now();
        if (now - last < 150 && ratio < 1) return;
        last = now;
        send({ type: "progress", value: ratio });
      },
    });
    if (gen !== generation) return;
    const name = `${safeOutputBaseName(file.name)}_HDR10.mp4`;
    const blob = new Blob([output], { type: "video/mp4" });
    await send({ type: "begin", name, size: blob.size });
    for (let offset = 0; offset < blob.size; offset += CHUNK) {
      if (gen !== generation) return;
      const data = await toBase64(blob.slice(offset, offset + CHUNK));
      const ok = await send({ type: "chunk", data });
      if (ok === false || ok === "false") throw new Error("The converted video could not be saved.");
    }
    const out = getHDR10OutputDimensions(metadata);
    await send({
      type: "done",
      name,
      stats: `${formatBytes(blob.size)} · ${out.width} × ${out.height} · ${metadata.display.fps}`,
    });
  } catch (error) {
    fail(error, gen);
  } finally {
    if (gen === generation) controller = null;
  }
}

function cancelWork() {
  if (!controller) return;
  controller.abort();
  controller = null;
  terminateFFmpeg();
}

function cancel() {
  generation += 1;
  cancelWork();
}

globalThis.engine = { open, convert, cancel };
send({ type: "ready", encoder: canUseMultithreadCore() });
