/**
 * Spots media URLs that point at a private network, so a request that did not
 * declare the origin fails with a reason instead of failing on the receiver.
 *
 * The check reads the host as written. It never resolves DNS, so a public name
 * that resolves to a private address still reaches the receiver's own policy.
 */

import { normalizeOrigin, originFromUrl } from "./page-origin";

/** The rule an undeclared private address broke. It never names the URL or host. */
export const UNDECLARED_PRIVATE_ORIGIN_RULE =
  "item url is on a private address; declare its origin in privateNetworkOrigins";

function ipv4Octets(host: string): number[] | undefined {
  const parts = host.split(".");
  if (parts.length !== 4) return undefined;
  const octets = parts.map((part) => (/^\d{1,3}$/.test(part) ? Number(part) : NaN));
  return octets.every((value) => value >= 0 && value <= 255) ? octets : undefined;
}

function isPrivateIpv4(octets: number[]): boolean {
  const [a, b] = octets;
  return a === 10 ||
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && b === 168) ||
    (a === 100 && b >= 64 && b <= 127) || // CGNAT, used by many VPNs
    (a === 169 && b === 254);
}

function isPrivateIpv6(host: string): boolean {
  const value = host.toLowerCase();
  return /^f[cd][0-9a-f]{2}:/.test(value) || /^fe[89ab][0-9a-f]:/.test(value);
}

/** True when the URL's host is a private IPv4 or IPv6 literal, or a `.local` name. */
export function isPrivateNetworkUrl(value: string): boolean {
  let host: string;
  try {
    host = new URL(value).hostname.toLowerCase();
  } catch {
    return false;
  }
  if (host.startsWith("[") && host.endsWith("]")) return isPrivateIpv6(host.slice(1, -1));
  if (host.endsWith(".local") || host.endsWith(".local.")) return true;
  const octets = ipv4Octets(host);
  return octets !== undefined && isPrivateIpv4(octets);
}

type ItemUrls = {
  url: string;
  subtitles?: string[];
  subtitleResources?: { url: string }[];
};

/**
 * The first private origin used by [items] that is in neither [declared] nor
 * [approved], or undefined when every private address is covered.
 */
export function undeclaredPrivateOrigin(
  items: ItemUrls[],
  declared: string[] | undefined,
  approved: string[] = [],
): string | undefined {
  const covered = new Set(
    [...(declared ?? []), ...approved].map((value) => normalizeOrigin(value) ?? value),
  );
  for (const item of items) {
    const urls = [
      item.url,
      ...(item.subtitles ?? []),
      ...(item.subtitleResources ?? []).map((resource) => resource.url),
    ];
    for (const url of urls) {
      if (!isPrivateNetworkUrl(url)) continue;
      const origin = originFromUrl(url);
      if (origin !== null && !covered.has(origin)) return origin;
    }
  }
  return undefined;
}
