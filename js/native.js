// Bridges to the iOS and Android app shells.

export const IN_APP = /HDRPatcherApp\//.test(navigator.userAgent);
export const IS_ANDROID_APP = IN_APP && typeof globalThis.HDRBridge === "object";

// Stops the screen from sleeping during long conversions.
export function keepAwake(on) {
  if (!IN_APP) return;
  if (globalThis.HDRBridge) globalThis.HDRBridge.keepAwake(on);
  else globalThis.webkit?.messageHandlers?.hdr?.postMessage({ awake: on });
}

function toBase64(blob) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result).split(",", 2)[1] || "");
    reader.onerror = () => reject(reader.error || new Error("Could not read the video."));
    reader.readAsDataURL(blob);
  });
}

// Android WebView can't download blob: URLs, so bytes go over the bridge.
export async function saveToDevice(blob, name, onProgress) {
  const bridge = globalThis.HDRBridge;
  const id = bridge.begin(name, blob.type || "video/mp4");
  if (!id) throw new Error("The video could not be saved.");
  const chunk = 3 * 1024 * 1024;
  try {
    for (let offset = 0; offset < blob.size; offset += chunk) {
      const data = await toBase64(blob.slice(offset, offset + chunk));
      if (!bridge.write(id, data)) throw new Error("Writing the video failed.");
      onProgress?.(Math.min(1, (offset + chunk) / blob.size));
    }
  } catch (error) {
    bridge.abort(id);
    throw error;
  }
  const place = bridge.finish(id);
  if (!place) throw new Error("The video could not be saved.");
  return place;
}

