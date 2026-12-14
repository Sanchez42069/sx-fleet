// ESLint-konfiguration (ADR-0029). Kun udviklingsværktøj – distribueres ikke til kunder.
//
// De anbefalede regler hentes fra ESLints egne indbyggede regler (meta.docs.recommended),
// så vi ikke behøver ekstra pakker som @eslint/js og globals.
import { builtinRules } from "eslint/use-at-your-own-risk";

const recommended = Object.fromEntries(
  [...builtinRules]
    .filter(([, rule]) => rule.meta?.docs?.recommended)
    .map(([name]) => [name, "error"]),
);

const readonly = (names) => Object.fromEntries(names.map((name) => [name, "readonly"]));

const sharedGlobals = readonly([
  "console",
  "setTimeout",
  "clearTimeout",
  "setInterval",
  "clearInterval",
  "queueMicrotask",
  "structuredClone",
  "URL",
  "URLSearchParams",
  "TextEncoder",
  "TextDecoder",
  "AbortController",
]);

const nodeGlobals = readonly(["process", "Buffer"]);

// NUI kører i FiveM's indlejrede Chromium. GetParentResourceName leveres af FiveM.
const browserGlobals = readonly([
  "window",
  "document",
  "navigator",
  "fetch",
  "localStorage",
  "performance",
  "requestAnimationFrame",
  "cancelAnimationFrame",
  "Audio",
  "AudioContext",
  "CustomEvent",
  "Event",
  "KeyboardEvent",
  "MutationObserver",
  "HTMLElement",
  "GetParentResourceName",
]);

export default [
  {
    ignores: [
      "reference/**", // Låste referencer (simulation S14, specifikation v1.0) – lintes og formateres aldrig.
      "resources/*/bridge/**", // Genereret af build (ADR-0002).
      "packages/test-kit/vendor/**",
      "test-server/data/**",
      ".lua/**",
      ".luarocks/**",
      "lua_modules/**",
      "dist/**",
      "dist-test/**",
      "dist-visual/**",
      "coverage/**",
    ],
  },
  {
    files: ["**/*.{js,mjs,cjs}"],
    languageOptions: {
      ecmaVersion: 2023,
      sourceType: "module",
      globals: sharedGlobals,
    },
    linterOptions: {
      reportUnusedDisableDirectives: "error",
    },
    rules: {
      ...recommended,
      "no-unused-vars": ["error", { argsIgnorePattern: "^_", varsIgnorePattern: "^_" }],
      eqeqeq: ["error", "always"],
      "no-var": "error",
      "prefer-const": "error",
    },
  },
  {
    files: ["*.{js,mjs,cjs}", "tools/**/*.{js,mjs,cjs}"],
    languageOptions: { globals: { ...sharedGlobals, ...nodeGlobals } },
  },
  {
    files: ["resources/*/web/**/*.js", "packages/nui-shared/**/*.js"],
    languageOptions: { globals: { ...sharedGlobals, ...browserGlobals } },
  },
  {
    // Udviklingssiden til NUI (fase 2) kører i browseren. server.mjs kører i Node.
    files: ["tools/nui-dev/**/*.js"],
    languageOptions: {
      globals: { ...sharedGlobals, ...browserGlobals, ...readonly(["location"]) },
    },
  },
];
