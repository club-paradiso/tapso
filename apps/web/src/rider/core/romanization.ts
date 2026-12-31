// Search keys only. Same letter tables, sound changes and facility order as StopNameRomanization.swift.
const initials = ["g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "", "j", "jj", "ch", "k", "t", "p", "h"];
const medials = ["a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo", "u", "wo", "we", "wi", "yu", "eu", "ui", "i"];
const finals = ["", "k", "k", "k", "n", "n", "n", "t", "l", "k", "m", "l", "l", "l", "p", "l", "m", "p", "p", "t", "t", "ng", "t", "t", "k", "t", "p", "t"];
const carry: Record<number, [string,string]> = {"1": ["", "g"], "2": ["", "kk"], "3": ["k", "s"], "4": ["", "n"], "5": ["n", "j"], "7": ["", "d"], "8": ["", "r"], "9": ["l", "g"], "10": ["l", "m"], "11": ["l", "b"], "12": ["l", "s"], "13": ["l", "t"], "14": ["l", "p"], "16": ["", "m"], "17": ["", "b"], "18": ["p", "s"], "19": ["", "s"], "20": ["", "ss"], "22": ["", "j"], "23": ["", "ch"], "24": ["", "k"], "25": ["", "t"], "26": ["", "p"]};
const terms: [string,string][] = [["elementaryschool", "초등학교"], ["middleschool", "중학교"], ["highschool", "고등학교"], ["communitycenter", "주민센터"], ["healthcenter", "보건소"], ["policestation", "경찰서"], ["postoffice", "우체국"], ["cityhall", "시청"], ["university", "대학교"], ["intersection", "교차로"], ["gymnasium", "체육관"], ["apartment", "아파트"], ["waterfall", "폭포"], ["hospital", "병원"], ["terminal", "터미널"], ["entrance", "입구"], ["library", "도서관"], ["stadium", "경기장"], ["airport", "공항"], ["village", "마을"], ["museum", "박물관"], ["church", "교회"], ["market", "시장"], ["school", "학교"], ["beach", "해수욕장"], ["hotel", "호텔"], ["park", "공원"]];

export function romanKeys(name: string) {
  const parts = [...name].map(char => {
    const n = char.codePointAt(0)! - 0xac00;
    if (n < 0 || n > 11171) return { onset: "", vowel: char, final: "", code: 0, hangul: false };
    return { onset: initials[Math.floor(n/588)]!, vowel: medials[Math.floor(n%588/28)]!,
      final: finals[n%28]!, code: n%28, hangul: true };
  });
  const join = () => parts.map(p => p.onset + p.vowel + p.final).join("");
  const plain = join();
  for (let i = 1; i < parts.length; i++) {
    const a = parts[i-1]!, b = parts[i]!;
    if (!a.code || !b.hangul) continue;
    const move = carry[a.code];
    if (!b.onset && move) [a.final, b.onset] = move;
    else if (b.onset === "r") {
      if (["n","l"].includes(a.final)) a.final = b.onset = "l";
      else if (["k","p","m","ng"].includes(a.final)) {
        b.onset = "n";
        if (a.final === "k") a.final = "ng";
        if (a.final === "p") a.final = "m";
      }
    } else if (["n","m"].includes(b.onset)) {
      if (a.final === "l" && b.onset === "n") b.onset = "l";
      a.final = ({k:"ng",t:"n",p:"m"} as Record<string,string>)[a.final] ?? a.final;
    }
  }
  return [plain, join()];
}

export function latinRank(needle: string, name: string, keys: string[]) {
  if (keys.includes(needle)) return 0;
  if (keys.some(k => k.startsWith(needle))) return 1;
  if (keys.some(k => k.includes(needle))) return 2;
  const term = terms.find(([en]) => needle.includes(en));
  if (!term || !name.includes(term[1])) return null;
  const rest = needle.replace(term[0], "");
  return !rest || (rest.length >= 2 && keys.some(k => k.includes(rest))) ? 3 : null;
}
