/**
 * The curated tourist stops (`TouristStopGuides.swift`, extracted verbatim to
 * `generated/tourist-guides.json`). A foreign spot name resolves only through
 * these guides, each to the catalog place of its official Korean stop name,
 * so a query can never invent a stop or a translation.
 */

import guidesJson from "../generated/tourist-guides.json" with { type: "json" };
import { placeName, type DestinationPlace, type DestinationSearchIndex } from "./catalog.ts";
import type { Language } from "./i18n.ts";

export interface TouristGuide {
  stopId: string;
  poleIDs: string[];
  stopNameKo: string;
  spotNameKo: string;
  spotNameEn: string;
  spotNameZh: string;
  spotNameJa: string;
  blurbEn: string;
  blurbZh: string;
  blurbJa: string;
}

export const TOURIST_GUIDES: readonly TouristGuide[] = guidesJson as TouristGuide[];

function isAscii(text: string): boolean {
  for (let i = 0; i < text.length; i += 1) if (text.charCodeAt(i) > 0x7f) return false;
  return true;
}

/** Latin queries need two characters; one Han or kana character is already a word. */
export function guideMatches(guide: TouristGuide, query: string): boolean {
  const needle = query.trim().toLowerCase();
  if ([...needle].length < (isAscii(needle) ? 2 : 1)) return false;
  return [guide.spotNameKo, guide.spotNameEn, guide.spotNameZh, guide.spotNameJa].some((name) => name.toLowerCase().includes(needle));
}

export function touristSearch(index: DestinationSearchIndex, query: string): DestinationPlace[] {
  const poles = new Set(TOURIST_GUIDES.filter(g => guideMatches(g, query)).flatMap(g => g.poleIDs));
  if (poles.size === 0) return [];
  return index.places.filter(p => p.stopIndexes.some(i => poles.has(index.catalog.stops[i]!.id)))
    .sort((a,b) => Number(a.name.includes("입구")) - Number(b.name.includes("입구")));
}

export function guideFor(place: DestinationPlace, index?: DestinationSearchIndex): TouristGuide | undefined {
  return TOURIST_GUIDES.find((guide) => placeName(guide.stopNameKo) === place.name || (index && place.stopIndexes.some(i => guide.poleIDs.includes(index.catalog.stops[i]!.id))));
}

export function spotName(guide: TouristGuide, language: Language): string {
  switch (language) {
    case "ko": return guide.spotNameKo;
    case "en": return guide.spotNameEn;
    case "ja": return guide.spotNameJa;
    case "zh-Hans": return guide.spotNameZh;
  }
}

export function blurb(guide: TouristGuide, language: Language): string | null {
  switch (language) {
    case "ko": return null;
    case "en": return guide.blurbEn;
    case "ja": return guide.blurbJa;
    case "zh-Hans": return guide.blurbZh;
  }
}
