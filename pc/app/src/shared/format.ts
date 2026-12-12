// Formatting shared by the chat, the self-check and the panels (Foundation formatters in the original).

/** ByteCountFormatter (.file, adaptive): decimal units; 0 decimals up to KB, 1 for MB, 2 from GB,
 *  trailing zeros dropped ("12.35 GB", "980.4 MB", "512 KB"). Korean writes no space ("12.35GB"). */
export function byteCount(bytes: number, ko = false): string {
  const units = ['bytes', 'KB', 'MB', 'GB', 'TB'];
  let value = Math.max(0, bytes);
  let u = 0;
  while (value >= 1000 && u < units.length - 1) { value /= 1000; u++; }
  const digits = u <= 1 ? 0 : u === 2 ? 1 : 2;
  let text = value.toFixed(digits);
  if (text.includes('.')) text = text.replace(/0+$/, '').replace(/\.$/, '');
  if (u === 0) {
    if (ko) return `${text}바이트`;
    if (bytes === 0) return 'Zero KB';
    return `${text} ${bytes === 1 ? 'byte' : 'bytes'}`;
  }
  return ko ? `${text}${units[u]}` : `${text} ${units[u]}`;
}

/** "m:ss" (AttachmentReader.clock). */
export function clock(seconds: number): string {
  const s = Math.round(Math.max(0, seconds));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

/** Date.formatted(date: .abbreviated, time: .standard) ("Dec 7, 2026, 3:04:05 PM"; the PC's locale). */
export function dateTime(unixSeconds: number): string {
  return new Date(unixSeconds * 1000).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'medium' });
}

/** Date.formatted(date: .omitted, time: .standard) ("3:04:05 PM"). */
export function timeOfDay(unixSeconds: number): string {
  return new Date(unixSeconds * 1000).toLocaleTimeString(undefined, { timeStyle: 'medium' });
}
