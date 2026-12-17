// Match the renderer in lib/step_suricata.sh. Interface addresses and
// LAN_CIDR govern other parts of the installation.
export const PRIVATE_NETS = "192.168.0.0/16,10.0.0.0/8,172.16.0.0/12";

function address(text) {
  if (typeof text !== "string") return null;
  if (text.includes(":")) {
    if (!/^[\da-f:.]+$/i.test(text)) return null;
    // The browser validates and canonicalizes compressed and mixed IPv6.
    try {
      const host = new URL("http://[" + text + "]/").hostname.slice(1, -1);
      const [left, right] = host.split("::").map((part) => part ? part.split(":") : []);
      const words = right ? [...left, ...Array(8 - left.length - right.length).fill("0"), ...right] : left;
      return { bits: 128, value: BigInt("0x" + words.map((w) => w.padStart(4, "0")).join("")) };
    } catch {
      return null;
    }
  }
  const bytes = text.split(".");
  if (bytes.length !== 4 || bytes.some((b) => !/^(0|[1-9]\d{0,2})$/.test(b) || Number(b) > 255)) return null;
  return { bits: 32, value: bytes.reduce((n, b) => n * 256n + BigInt(b), 0n) };
}

function network(text) {
  const [ip, prefix, extra] = text.split("/");
  const addr = address(ip);
  if (!addr || extra !== undefined || (prefix !== undefined && !/^\d{1,3}$/.test(prefix))) return null;
  const length = prefix === undefined ? addr.bits : Number(prefix);
  if (length > addr.bits) return null;
  const shift = BigInt(addr.bits - length);
  const base = addr.value >> shift;
  return (host) => host.bits === addr.bits && (host.value >> shift) === base;
}

export function homePairs(home, endpoints) {
  if (typeof home !== "string" || !home || !endpoints?.length) return null;
  const nets = (home === "auto" ? PRIVATE_NETS : home).split(",").map((part) => network(part.trim()));
  if (nets.some((net) => !net)) return null;
  const pairs = new Set();
  let usable = 0;
  for (const [src, dst] of endpoints) {
    const a = address(src);
    const b = address(dst);
    if (!a || !b || a.bits !== b.bits || a.value === b.value) continue;
    if ([a, b].some(({ value, bits }) => !value || (bits === 32 ? value >= 0xe0000000n : value >> 120n === 255n))) continue;
    usable++;
    if (nets.some((net) => net(a)) && nets.some((net) => net(b))) {
      const [first, second] = a.value < b.value ? [a, b] : [b, a];
      pairs.add(a.bits + ":" + first.value + ":" + second.value);
    }
  }
  return usable ? pairs.size : null;
}
