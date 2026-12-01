/**
 * Four languages, one formatter. Shared keys come from the iPhone app's
 * string tables; web-only keys from `webCopy.ts`. A missing key falls back to
 * Korean, then to the key itself, so a gap is visible rather than blank.
 */

import ko from "../generated/native-copy.ko.json" with { type: "json" };
import en from "../generated/native-copy.en.json" with { type: "json" };
import ja from "../generated/native-copy.ja.json" with { type: "json" };
import zh from "../generated/native-copy.zh-Hans.json" with { type: "json" };
import { WEB_COPY } from "./webCopy.ts";

export const LANGUAGES = ["ko", "en", "ja", "zh-Hans"] as const;
export type Language = (typeof LANGUAGES)[number];

export const LANGUAGE_NAMES: Record<Language, string> = {
  ko: "한국어",
  en: "English",
  ja: "日本語",
  "zh-Hans": "简体中文",
};

const TABLES: Record<Language, Record<string, string>> = {
  ko: { ...(ko as Record<string, string>), ...WEB_COPY.ko },
  en: { ...(en as Record<string, string>), ...WEB_COPY.en },
  ja: { ...(ja as Record<string, string>), ...WEB_COPY.ja },
  "zh-Hans": { ...(zh as Record<string, string>), ...WEB_COPY["zh-Hans"] },
};

export function hasKey(language: Language, key: string): boolean {
  return Object.hasOwn(TABLES[language], key);
}

export function allKeys(language: Language): string[] {
  return Object.keys(TABLES[language]);
}

/** The best supported language for a list of BCP 47 tags (`navigator.languages`). */
export function negotiate(tags: readonly string[]): Language {
  for (const raw of tags) {
    const tag = raw.toLowerCase();
    if (tag.startsWith("ko")) return "ko";
    if (tag.startsWith("ja")) return "ja";
    if (tag === "zh" || tag.startsWith("zh-hans") || tag.startsWith("zh-cn") || tag.startsWith("zh-sg")) return "zh-Hans";
    if (tag.startsWith("en")) return "en";
  }
  return "ko";
}

/**
 * Swift `String(format:)` placeholders as the tables use them: `%@`, `%ld`,
 * `%d`, and positional `%1$@` / `%2$ld`. `%%` is a literal percent sign.
 */
export function format(template: string, args: ReadonlyArray<string | number>): string {
  let next = 0;
  return template.replace(/%(?:(\d+)\$)?(@|ld|d|lld)|%%/g, (match, position: string | undefined) => {
    if (match === "%%") return "%";
    const index = position !== undefined ? Number(position) - 1 : next++;
    const value = args[index];
    return value === undefined ? "" : String(value);
  });
}

export type Translate = (key: string, ...args: Array<string | number>) => string;

/** A count-aware lookup: `key.one` when the count is one and the table has it. */
export function translator(language: Language): Translate {
  return (key, ...args) => {
    const first = args[0];
    const pluralKey = typeof first === "number" && first === 1 && hasKey(language, `${key}.one`) ? `${key}.one` : key;
    const template = TABLES[language][pluralKey] ?? TABLES.ko[pluralKey] ?? TABLES.ko[key] ?? key;
    return format(template, args);
  };
}

/** Text direction and the `lang` attribute value for a language. */
export function htmlLang(language: Language): string {
  return language === "zh-Hans" ? "zh-Hans" : language;
}
