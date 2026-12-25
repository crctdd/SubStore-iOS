#!/usr/bin/env bash
set -euo pipefail

# Run from the installed, pinned Sub-Store frontend checkout. This bundles
# only the editor's language utilities for JavaScriptCore, without a web UI.
destination="${1:?usage: build_native_editor_tools.sh <output-directory>}"
esbuild=(node_modules/.pnpm/esbuild@*/node_modules/esbuild/bin/esbuild)
if [[ ${#esbuild[@]} != 1 || ! -x "${esbuild[0]}" ]]; then
    echo 'Expected the pinned frontend esbuild binary' >&2
    exit 1
fi
mkdir -p "$destination"
"${esbuild[0]}" --bundle --format=iife --platform=browser --target=safari15 --minify \
    --loader=ts --sourcefile=native-editor-tools.ts --outfile="$destination/native-editor-tools.js" <<'JS'
import { detectEditorLanguage, formatEditorCode } from "./src/views/editCode/editorLanguages";
Object.assign(globalThis, {
  detectStoreEditorLanguage(code, done) {
    detectEditorLanguage(code).then(done, () => done("plaintext"));
  },
  formatStoreEditorCode(language, code, done) {
    const resolved = language === "auto" ? detectEditorLanguage(code) : Promise.resolve(language);
    resolved.then(lang => formatEditorCode(lang, code))
      .then(result => done(result.ok ? result.code : null, result.reason || ""), () => done(null, "invalid"));
  },
});
JS
