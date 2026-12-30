// Feature flag configuration: stored in pk_private.pk_configuration under
// `global_feature_flags` as a FeatureFlags.plist (XML plist) document.
// Parsing and validation are server-side so the Management app cannot save a
// malformed plist that the native apps would reject.

export const FEATURE_FLAGS_CONFIG_KEY = "global_feature_flags";
export const FEATURE_FLAGS_FILE_NAME = "FeatureFlags.plist";
export const FEATURE_FLAGS_MAX_BYTES = 512 * 1024;

export type FeatureDevelopmentPhase = "Internal" | "Beta" | "Production";
export type FeatureSupportedPlatform = "iOS" | "macOS" | "Both";
export type PlistScalar = string | boolean | number;

export interface FeatureFlagEntry {
  IsEnabled: boolean;
  DevelopmentPhase: FeatureDevelopmentPhase;
  SupportedPlatform: FeatureSupportedPlatform;
}

export interface ParsedFeatureFlags {
  flags: Record<string, FeatureFlagEntry>;
  config: Record<string, PlistScalar>;
}

export interface FeatureFlagsValidation {
  ok: boolean;
  message?: string;
  data?: ParsedFeatureFlags;
}

const PHASES = new Set<string>(["Internal", "Beta", "Production"]);
const PLATFORMS = new Set<string>(["iOS", "macOS", "Both"]);
export const ADKIT_FREQUENCY_VALUES = ["disabled", "minimal", "low", "balanced", "high", "maximum", "custom"];
export const ADKIT_PROVIDER_VALUES = ["automatic", "googleAdMob", "listenifyAds", "custom", "mock", "none"];
const ADKIT_FREQUENCY = new Set(ADKIT_FREQUENCY_VALUES);
const ADKIT_PROVIDER = new Set(ADKIT_PROVIDER_VALUES);
const KEY_PATTERN = /^[A-Za-z0-9][A-Za-z0-9_.-]{0,159}$/;
const FLAG_SUFFIX = ".isEnabled";
const MAX_ENTRIES = 2000;
const MAX_STRING_LENGTH = 200;

class PlistError extends Error {}

type Token = { type: "open" | "close" | "self"; name: string } | { type: "text"; value: string };

const ALLOWED_TAGS = new Set(["plist", "dict", "key", "string", "true", "false", "integer", "real", "array"]);

function decodeEntities(value: string): string {
  const decoded = value.replace(/&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos);/g, (_match, entity: string) => {
    switch (entity) {
      case "amp": return "&";
      case "lt": return "<";
      case "gt": return ">";
      case "quot": return "\"";
      case "apos": return "'";
      default: {
        const hex = entity.startsWith("#x");
        const code = Number.parseInt(entity.slice(hex ? 2 : 1), hex ? 16 : 10);
        return Number.isFinite(code) ? String.fromCodePoint(code) : "";
      }
    }
  });
  if (/&[#A-Za-z0-9]+;/.test(decoded)) throw new PlistError("The plist contains an unsupported XML entity.");
  return decoded;
}

function tokenize(xml: string): Token[] {
  const tokens: Token[] = [];
  let i = 0;
  while (i < xml.length) {
    const lt = xml.indexOf("<", i);
    if (lt === -1) {
      const rest = xml.slice(i);
      if (rest.trim()) tokens.push({ type: "text", value: rest });
      break;
    }
    if (lt > i) tokens.push({ type: "text", value: xml.slice(i, lt) });
    if (xml.startsWith("<!--", lt)) {
      const end = xml.indexOf("-->", lt + 4);
      if (end === -1) throw new PlistError("The plist has an unclosed comment.");
      i = end + 3;
      continue;
    }
    if (xml.startsWith("<?", lt)) {
      const end = xml.indexOf("?>", lt + 2);
      if (end === -1) throw new PlistError("The plist has an unclosed processing instruction.");
      i = end + 2;
      continue;
    }
    if (xml.startsWith("<!DOCTYPE", lt)) {
      const end = xml.indexOf(">", lt + 9);
      if (end === -1) throw new PlistError("The plist has an unclosed DOCTYPE.");
      i = end + 1;
      continue;
    }
    if (xml.startsWith("<!", lt)) throw new PlistError("The plist contains an unsupported declaration.");
    const gt = xml.indexOf(">", lt + 1);
    if (gt === -1) throw new PlistError("The plist has an unclosed tag.");
    const body = xml.slice(lt + 1, gt).trim();
    if (!body) throw new PlistError("The plist has an empty tag.");
    if (body.startsWith("/")) {
      const name = body.slice(1).trim();
      if (!ALLOWED_TAGS.has(name)) throw new PlistError(`Unsupported plist tag </${name}>.`);
      tokens.push({ type: "close", name });
    } else if (body.endsWith("/")) {
      const name = body.slice(0, -1).trim().split(/\s+/)[0];
      if (!ALLOWED_TAGS.has(name)) throw new PlistError(`Unsupported plist tag <${name}/>.`);
      tokens.push({ type: "self", name });
    } else {
      const parts = body.split(/\s+/);
      const name = parts[0];
      if (!ALLOWED_TAGS.has(name)) throw new PlistError(`Unsupported plist tag <${name}>.`);
      if (parts.length > 1 && name !== "plist") throw new PlistError(`Unexpected attributes on <${name}>.`);
      tokens.push({ type: "open", name });
    }
    i = gt + 1;
  }
  return tokens;
}

class PlistReader {
  private pos = 0;
  constructor(private readonly tokens: Token[]) {}

  private skipWhitespace(): void {
    while (this.pos < this.tokens.length) {
      const token = this.tokens[this.pos];
      if (token.type === "text" && token.value.trim() === "") this.pos += 1;
      else break;
    }
  }

  private consume(): Token {
    this.skipWhitespace();
    const token = this.tokens[this.pos];
    if (!token) throw new PlistError("The plist ends unexpectedly.");
    this.pos += 1;
    return token;
  }

  parseDocument(): unknown {
    this.skipWhitespace();
    const first = this.tokens[this.pos];
    if (!first || first.type !== "open" || first.name !== "plist") {
      throw new PlistError("The file must have a <plist> root element.");
    }
    this.pos += 1;
    const value = this.parseValue();
    const close = this.consume();
    if (close.type !== "close" || close.name !== "plist") {
      throw new PlistError("The <plist> root must contain one value.");
    }
    for (const token of this.tokens.slice(this.pos)) {
      if (token.type !== "text" || token.value.trim() !== "") {
        throw new PlistError("Unexpected content after </plist>.");
      }
    }
    return value;
  }

  private parseValue(): unknown {
    const token = this.consume();
    if (token.type === "self") {
      if (token.name === "true") return true;
      if (token.name === "false") return false;
      if (token.name === "string") return "";
      if (token.name === "dict") return {};
      if (token.name === "array") return [];
      throw new PlistError(`The empty tag <${token.name}/> is not valid here.`);
    }
    if (token.type !== "open") throw new PlistError("Unexpected plist content.");
    switch (token.name) {
      case "dict":
        return this.parseDict();
      case "array":
        return this.parseArray();
      case "string":
        return this.readText("string");
      case "integer": {
        const text = this.readText("integer").trim();
        if (!/^-?\d+$/.test(text)) throw new PlistError("An <integer> value is not a whole number.");
        return Number(text);
      }
      case "real": {
        const text = this.readText("real").trim();
        const value = Number(text);
        if (!Number.isFinite(value)) throw new PlistError("A <real> value is not a number.");
        return value;
      }
      case "true":
      case "false": {
        const text = this.readText(token.name);
        if (text.trim() !== "") throw new PlistError(`<${token.name}> must not contain text.`);
        return token.name === "true";
      }
      default:
        throw new PlistError(`Unsupported plist tag <${token.name}>.`);
    }
  }

  private readText(name: string): string {
    let text = "";
    while (true) {
      const token = this.consume();
      if (token.type === "text") {
        text += token.value;
        continue;
      }
      if (token.type === "close" && token.name === name) return decodeEntities(text);
      throw new PlistError(`Unexpected plist structure inside <${name}>.`);
    }
  }

  private parseDict(): Record<string, unknown> {
    const dict: Record<string, unknown> = {};
    let count = 0;
    while (true) {
      const token = this.consume();
      if (token.type === "close" && token.name === "dict") return dict;
      if (token.type === "open" && token.name === "key") {
        const key = this.readText("key");
        if (!key) throw new PlistError("A <dict> key is empty.");
        if (Object.prototype.hasOwnProperty.call(dict, key)) {
          throw new PlistError(`The plist contains the duplicate key "${key.slice(0, 80)}".`);
        }
        dict[key] = this.parseValue();
        count += 1;
        if (count > MAX_ENTRIES) throw new PlistError("The plist has too many entries.");
        continue;
      }
      throw new PlistError("Each <dict> entry must start with <key>.");
    }
  }

  private parseArray(): unknown[] {
    const array: unknown[] = [];
    while (true) {
      this.skipWhitespace();
      const token = this.tokens[this.pos];
      if (!token) throw new PlistError("The plist ends unexpectedly inside <array>.");
      if (token.type === "close" && token.name === "array") {
        this.pos += 1;
        return array;
      }
      array.push(this.parseValue());
      if (array.length > MAX_ENTRIES) throw new PlistError("The plist has too many entries.");
    }
  }
}

export function parseFeatureFlagsPlist(input: unknown): FeatureFlagsValidation {
  if (typeof input !== "string" || !input.trim()) {
    return { ok: false, message: "The FeatureFlags.plist contents are empty." };
  }
  if (new TextEncoder().encode(input).length > FEATURE_FLAGS_MAX_BYTES) {
    return { ok: false, message: "FeatureFlags.plist must be 512 KB or smaller." };
  }
  let raw: unknown;
  try {
    raw = new PlistReader(tokenize(input)).parseDocument();
  } catch (error) {
    return {
      ok: false,
      message: error instanceof PlistError ? error.message : "FeatureFlags.plist could not be read.",
    };
  }
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return { ok: false, message: "FeatureFlags.plist must contain a dictionary at the root." };
  }
  const entries = raw as Record<string, unknown>;
  const keys = Object.keys(entries);
  if (keys.length > MAX_ENTRIES) return { ok: false, message: "FeatureFlags.plist has too many entries." };

  const flags: Record<string, FeatureFlagEntry> = {};
  const config: Record<string, PlistScalar> = {};

  for (const key of keys.sort()) {
    if (!KEY_PATTERN.test(key)) {
      return { ok: false, message: `Invalid key "${key.slice(0, 80)}". Use letters, digits, dots, dashes and underscores.` };
    }
    const value = entries[key];
    if (key.endsWith(FLAG_SUFFIX)) {
      if (!value || typeof value !== "object" || Array.isArray(value)) {
        return { ok: false, message: `Flag "${key}" must be a dictionary with IsEnabled, DevelopmentPhase and SupportedPlatform.` };
      }
      const fields = value as Record<string, unknown>;
      const extra = Object.keys(fields).filter((field) => !["IsEnabled", "DevelopmentPhase", "SupportedPlatform"].includes(field));
      if (extra.length > 0) {
        return { ok: false, message: `Flag "${key}" has unsupported field "${extra[0].slice(0, 60)}".` };
      }
      if (typeof fields.IsEnabled !== "boolean") {
        return { ok: false, message: `Flag "${key}" needs a true or false IsEnabled value.` };
      }
      if (typeof fields.DevelopmentPhase !== "string" || !PHASES.has(fields.DevelopmentPhase)) {
        return { ok: false, message: `Flag "${key}" needs DevelopmentPhase Internal, Beta or Production.` };
      }
      if (typeof fields.SupportedPlatform !== "string" || !PLATFORMS.has(fields.SupportedPlatform)) {
        return { ok: false, message: `Flag "${key}" needs SupportedPlatform iOS, macOS or Both.` };
      }
      flags[key] = {
        IsEnabled: fields.IsEnabled,
        DevelopmentPhase: fields.DevelopmentPhase as FeatureDevelopmentPhase,
        SupportedPlatform: fields.SupportedPlatform as FeatureSupportedPlatform,
      };
    } else if (typeof value === "string") {
      if (value.length > MAX_STRING_LENGTH) {
        return { ok: false, message: `Configuration "${key}" is longer than ${MAX_STRING_LENGTH} characters.` };
      }
      config[key] = value;
    } else if (typeof value === "boolean") {
      config[key] = value;
    } else if (typeof value === "number" && Number.isFinite(value)) {
      config[key] = value;
    } else {
      return { ok: false, message: `Configuration "${key}" must be a string, boolean or number.` };
    }
  }

  if (Object.keys(flags).length === 0) {
    return { ok: false, message: "FeatureFlags.plist must contain at least one flag ending with .isEnabled." };
  }

  const frequency = config["com.Listenify.AdKit.frequency"];
  if (frequency !== undefined && (typeof frequency !== "string" || !ADKIT_FREQUENCY.has(frequency))) {
    return { ok: false, message: `com.Listenify.AdKit.frequency must be one of: ${ADKIT_FREQUENCY_VALUES.join(", ")}.` };
  }
  const provider = config["com.Listenify.AdKit.provider"];
  if (provider !== undefined && (typeof provider !== "string" || !ADKIT_PROVIDER.has(provider))) {
    return { ok: false, message: `com.Listenify.AdKit.provider must be one of: ${ADKIT_PROVIDER_VALUES.join(", ")}.` };
  }

  return { ok: true, data: { flags, config } };
}

export interface FeatureFlagsDiff {
  flags_count: number;
  enabled_count: number;
  config_count: number;
  added_flags: string[];
  removed_flags: string[];
  changed_flags: string[];
  added_config: string[];
  removed_config: string[];
  changed_config: string[];
}

function clip(values: string[]): string[] {
  return values.slice(0, 50);
}

export function diffFeatureFlags(previous: ParsedFeatureFlags | null, next: ParsedFeatureFlags): FeatureFlagsDiff {
  const addedFlags: string[] = [];
  const removedFlags: string[] = [];
  const changedFlags: string[] = [];
  const addedConfig: string[] = [];
  const removedConfig: string[] = [];
  const changedConfig: string[] = [];

  if (previous) {
    for (const key of Object.keys(next.flags)) {
      const before = previous.flags[key];
      const after = next.flags[key];
      if (!before) addedFlags.push(key);
      else if (before.IsEnabled !== after.IsEnabled || before.DevelopmentPhase !== after.DevelopmentPhase || before.SupportedPlatform !== after.SupportedPlatform) {
        changedFlags.push(key);
      }
    }
    for (const key of Object.keys(previous.flags)) {
      if (!next.flags[key]) removedFlags.push(key);
    }
    for (const key of Object.keys(next.config)) {
      if (!Object.prototype.hasOwnProperty.call(previous.config, key)) addedConfig.push(key);
      else if (previous.config[key] !== next.config[key]) changedConfig.push(key);
    }
    for (const key of Object.keys(previous.config)) {
      if (!Object.prototype.hasOwnProperty.call(next.config, key)) removedConfig.push(key);
    }
  }

  return {
    flags_count: Object.keys(next.flags).length,
    enabled_count: Object.values(next.flags).filter((flag) => flag.IsEnabled).length,
    config_count: Object.keys(next.config).length,
    added_flags: clip(addedFlags.sort()),
    removed_flags: clip(removedFlags.sort()),
    changed_flags: clip(changedFlags.sort()),
    added_config: clip(addedConfig.sort()),
    removed_config: clip(removedConfig.sort()),
    changed_config: clip(changedConfig.sort()),
  };
}

/** Extract the plist XML string from a stored pk_configuration value. */
export function storedPlistFromConfigValue(value: unknown): string | null {
  if (typeof value === "string" && value.trim()) return value;
  if (value && typeof value === "object" && !Array.isArray(value)) {
    const plist = (value as Record<string, unknown>).plist;
    if (typeof plist === "string" && plist.trim()) return plist;
  }
  return null;
}
