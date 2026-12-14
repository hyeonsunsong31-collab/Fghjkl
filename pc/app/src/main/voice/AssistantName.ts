// Kyora's name in what the recogniser wrote.

/** Korean spellings of "Kyora" (WakeWordMatcher.koreanNames) and the endings of being called. */
const KOREAN_NAMES = ['쿄라', '교라', '꾜라', '키오라', '큐라'];
const VOCATIVES = ['', '야', '아', '님', '씨'];
const LEADS = ['hey', 'hi', 'ok', 'okay', 'yo', 'oi', 'hello'];

/** Only the name, perhaps after "hey" ("Kyora!", "Hey Kyora", "쿄라야"): being called. On the PC that
 *  wakes Kyora and is answered at once ("Kyora at your service, sir."), awake or asleep; the iPad
 *  needed "wake up Kyora" while asleep, and sent a bare name to the language model while awake. */
export async function isJustTheName(text: string, isAssistantName: (word: string) => Promise<boolean>): Promise<boolean> {
  const words = text.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean);
  while (words.length > 1 && LEADS.includes(words[0])) words.shift();
  if (words.length !== 1) return false;
  const word = words[0];
  if (KOREAN_NAMES.some((name) => VOCATIVES.some((v) => word === name + v))) return true;
  if (!/^\p{Script=Latin}+$/u.test(word)) return false;
  return isAssistantName(word).catch(() => false);
}
