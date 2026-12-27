// @ts-ignore -- bun:test is provided by the bun test runner
import { describe, expect, test } from "bun:test";
import { getSafeRedirect, isAllowedReturnUrl } from "../lib/safe-redirect";

describe("getSafeRedirect", () => {
  test("keeps in-app paths", () => {
    expect(getSafeRedirect("/portal")).toBe("/portal");
    expect(getSafeRedirect("/onboarding?step=plan")).toBe("/onboarding?step=plan");
  });
  test("rejects links that leave the site", () => {
    for (const bad of ["//evil.com", "/\\evil.com", "/\\/evil.com", "https://evil.com", "/a\\b", "/\t/evil.com", "/login", "", undefined]) {
      expect(getSafeRedirect(bad)).toBeNull();
    }
  });
});

describe("isAllowedReturnUrl", () => {
  test("allows this site's own addresses", () => {
    for (const ok of [
      "https://pilateswithjon.com",
      "https://www.pilateswithjon.com/profile",
      "https://pilates-pal-hub.lovable.app",
      "https://id-preview--194d0e5a-390f-4ef0-8e1a-d99ea2a5d137.lovable.app",
      "http://localhost:8080",
    ]) expect(isAllowedReturnUrl(ok)).toBe(true);
  });
  test("rejects other websites", () => {
    for (const bad of [
      "https://evil.com",
      "https://pilateswithjon.com.evil.com",
      "https://pilateswithjon.com@evil.com",
      "http://pilateswithjon.com",
      "https://someone-else.lovable.app",
      "javascript:alert(1)",
      "not a url",
    ]) expect(isAllowedReturnUrl(bad)).toBe(false);
  });
});
