#!/usr/bin/env node
// One-off passkey proof over CDP with a Chromium virtual authenticator: enroll a
// passkey in Settings, a double-clicked passkey login, a passkey login that
// survives a LiveView reconnect, and the passkey sudo prompt. The harness
// `browser` commands cannot do this: the virtual authenticator lives only as
// long as one CDP session, and each command reconnects.
// WebAuthn needs the origin the server's RP id names, http://localhost:<port>,
// not 127.0.0.1, so this runs in its own incognito context on localhost and
// logs in there with the seeded password.
// Run: node ./.cursor/skills/verify-pinventory/scripts/passkey-check.mjs
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright-core";

const here = dirname(fileURLToPath(import.meta.url));
const state = JSON.parse(
  readFileSync(join(here, "../../../../tmp/verify-pinventory/run/state.json"), "utf8"),
);
const base = `http://localhost:${state.port}`;
const failures = [];
const check = (label, ok, detail = "") => {
  console.log(`${ok ? "ok" : "fail"} ${label}${detail ? ` ${detail}` : ""}`);
  if (!ok) failures.push(label);
};
const sqlite = (sql) => execFileSync("sqlite3", [state.databasePath, sql], { encoding: "utf8" }).trim();

const browser = await chromium.connectOverCDP(`http://127.0.0.1:${state.cdpPort}`);
const ctx = await browser.newContext();
try {
  const page = await ctx.newPage();
  page.setDefaultTimeout(15000);
  const cdp = await ctx.newCDPSession(page);
  await cdp.send("WebAuthn.enable");
  await cdp.send("WebAuthn.addVirtualAuthenticator", {
    options: {
      protocol: "ctap2",
      transport: "internal",
      hasResidentKey: true,
      hasUserVerification: true,
      isUserVerified: true,
      automaticPresenceSimulation: true,
    },
  });
  // Holds every navigator.credentials get() and create() until
  // __releasePrompts(), so a step can act while the prompt is open. A fresh
  // page load drops the hold.
  const holdPrompts = () =>
    page.evaluate(() => {
      const held = [];
      window.__releasePrompts = () => held.splice(0).forEach((go) => go());
      for (const name of ["get", "create"]) {
        const real = navigator.credentials[name].bind(navigator.credentials);
        navigator.credentials[name] = (options) =>
          new Promise((resolve) => held.push(resolve)).then(() => real(options));
      }
    });

  // Password login on the localhost origin.
  await page.goto(`${base}/user/log-in`);
  await page.fill("#user_email", state.email);
  await page.fill("#user_password", state.password);
  await page.click("#login_form_password button");
  await page.waitForSelector("#items-page");

  // Enroll.
  const before = Number(sqlite("select count(*) from users_passkeys where revoked_at is null;"));
  await page.goto(`${base}/user/settings`);
  await page.waitForSelector("#add-passkey-button:enabled");
  await page.click("#add-passkey-button");
  await page.waitForSelector("#flash-info");
  check("enroll adds a passkey row", (await page.locator("#passkeys li").count()) === before + 1);
  check("enroll flash", (await page.textContent("#flash-info"))?.includes("Passkey added."));
  check("enroll stores one credential", Number(sqlite("select count(*) from users_passkeys where revoked_at is null;")) === before + 1);

  // Tab switch: leaving Account while an Add passkey prompt is open
  // re-enables the button when you come back.
  await holdPrompts();
  await page.click("#add-passkey-button");
  await page.waitForSelector("#add-passkey-button:disabled");
  await page.click("#settings-tab-users");
  await page.waitForSelector("#settings-users");
  await page.click("#settings-tab-account");
  await page.waitForSelector("#passkeys-section");
  check("Add passkey is enabled again after a tab switch", await page.isEnabled("#add-passkey-button"));

  // Log out deletes this context's session row; a flash may cover the link.
  const logOut = async () => {
    await page.goto(`${base}/`);
    await page.waitForSelector("#items-page");
    await page.evaluate(() => document.querySelector('a[aria-label="Log out"]').click());
    await page.waitForSelector("#passkey-login-button:enabled");
  };

  // Double click: a second start that reaches the server while the first
  // prompt is open is ignored, so the first prompt still logs in. The button
  // disables itself after one click, so re-enable it by hand for the second.
  await logOut();
  await holdPrompts();
  await page.click("#passkey-login-button");
  await page.waitForSelector("#passkey-login-button:disabled");
  await page.evaluate(() => document.querySelector("#passkey-login-button").removeAttribute("disabled"));
  await page.click("#passkey-login-button");
  await page.evaluate(() => window.__releasePrompts());
  await page.waitForSelector("#items-page");
  check("second passkey start is ignored and the first prompt logs in", true);

  // Reconnect: a prompt opened before a LiveView reconnect still logs in after it.
  await logOut();
  await holdPrompts();
  await page.click("#passkey-login-button");
  await page.waitForSelector("#passkey-login-button:disabled");
  await page.evaluate(() => window.liveSocket.disconnect());
  await page.evaluate(() => window.liveSocket.connect());
  await page.waitForSelector("[data-phx-main].phx-connected");
  await page.evaluate(() => window.__releasePrompts());
  await page.waitForSelector("#items-page");
  check("passkey prompt survives a reconnect", true);

  // Sudo: an aged session gets Confirm with a passkey, which reopens Settings.
  sqlite(
    // Only the newest session, this context's, so the harness browser keeps sudo.
    "update users_tokens set authenticated_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now', '-30 minutes') " +
      "where id = (select id from users_tokens where context = 'session' order by inserted_at desc limit 1);",
  );
  await page.goto(`${base}/user/settings`);
  await page.waitForSelector("#passkey-login-button");
  check("sudo prompt offers a passkey", (await page.textContent("#passkey-login-button"))?.includes("Confirm with a passkey"));
  await page.click("#passkey-login-button");
  await page.waitForSelector("#settings-page");
  check("passkey sudo reopens Settings", true);
  await logOut();
} catch (err) {
  check("passkey flow", false, String(err?.message || err).split("\n")[0]);
} finally {
  await ctx.close();
  await browser.close();
}
process.exit(failures.length ? 1 : 0);
