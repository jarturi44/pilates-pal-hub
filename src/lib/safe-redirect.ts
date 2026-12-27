// Guards against links that would send a member to another website after
// sign-in or after a Stripe payment.

const PROJECT_ID = "194d0e5a-390f-4ef0-8e1a-d99ea2a5d137";
const ALLOWED_HOSTS = new Set([
  "pilateswithjon.com",
  "www.pilateswithjon.com",
  "pilates-pal-hub.lovable.app",
  "preview--pilates-pal-hub.lovable.app",
]);

/** True only for absolute URLs on this site's own addresses. */
export function isAllowedReturnUrl(value: string): boolean {
  let u: URL;
  try {
    u = new URL(value);
  } catch {
    return false;
  }
  if (u.username || u.password) return false;
  const host = u.hostname.toLowerCase();
  if (u.protocol === "http:") return host === "localhost" || host === "127.0.0.1";
  if (u.protocol !== "https:") return false;
  if (ALLOWED_HOSTS.has(host)) return true;
  return (
    host.includes(PROJECT_ID) &&
    (host.endsWith(".lovable.app") || host.endsWith(".lovableproject.com"))
  );
}

/** Returns an in-app path to go to after sign-in, or null when it is not safe. */
export function getSafeRedirect(redirect: string | undefined): string | null {
  if (!redirect) return null;
  // Must be a single-slash path: no "//", no backslashes (browsers read "/\" as "//"),
  // and no control characters that browsers strip before resolving.
  if (!/^\/(?![/\\])/.test(redirect)) return null;
  // eslint-disable-next-line no-control-regex
  if (/[\\\u0000-\u001f\u007f]/.test(redirect)) return null;
  if (redirect.startsWith("/login")) return null;
  try {
    if (new URL(redirect, "https://app.invalid").origin !== "https://app.invalid") return null;
  } catch {
    return null;
  }
  return redirect;
}
