// Run with tsx and a path to the pinned lang-core prompt.ts (with Zod installed).
import { readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";

const { generateSystemPrompt } = await import(pathToFileURL(resolve(process.argv[2])).href);
const library = JSON.parse(readFileSync(new URL("../../../src/library/openui-library.json", import.meta.url)));
const options = JSON.parse(readFileSync(new URL("options.json", import.meta.url)));
for (const [name, settings] of Object.entries(options)) {
  // The bundled export carries signature tables alongside the LibrarySpec.
  // builtinFunctions is a boolean in upstream PromptOptions, so project these
  // metadata tables out of the input before generating the reference.
  const { builtinFunctions, builtinActions, promptOptions, ...spec } = structuredClone(library);
  if (name === "tools") {
    spec.components.InventorySlot = {
      signature: "InventorySlot(item: string, children?: TextContent[], share?: @OpenUrl | @ToAssistant)",
      description: "An inventory card.\nCan open a link or continue the conversation.",
    };
  }
  const prompt = generateSystemPrompt({
    library: spec,
    promptOptions: { ...promptOptions, ...settings },
  });
  const snapshot = new URL(name + ".txt", import.meta.url);
  if (process.argv.includes("--check")) {
    if (readFileSync(snapshot, "utf8") !== prompt) {
      throw new Error(name + ".txt differs from lang-core output");
    }
  } else {
    writeFileSync(snapshot, prompt);
  }
}
