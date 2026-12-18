import type { OfferSummary } from '../../api/types';

/** Minúsculo e sem acento, para comparar nomes. */
export const plain = (text: string) => text.toLocaleLowerCase('pt-BR').normalize('NFD').replace(/\p{M}/gu, '');

/** Palavras do nome, sem números ("Picanha R$ 59,90" → picanha). */
export const words = (text: string) =>
  plain(text)
    .split(/[^a-z]+/)
    .filter((w) => w.length >= 3);

/**
 * Ofertas que podem entrar no lugar: as de nome parecido primeiro ("Picanha R$ 59,90" sugere "Picanha R$ 54,90",
 * mesmo agendada para amanhã), depois as no ar, e as vencidas por último. As que estão saindo não aparecem.
 */
export function replacementCandidates(
  offers: readonly OfferSummary[],
  leaving: readonly OfferSummary[],
): OfferSummary[] {
  const ids = new Set(leaving.map((o) => o.id));
  const leavingWords = new Set(leaving.flatMap((o) => words(o.name)));
  const score = (offer: OfferSummary) => words(offer.name).filter((w) => leavingWords.has(w)).length;
  const rank = (offer: OfferSummary) => (offer.status === 'live' ? 0 : 1);
  const last = (offer: OfferSummary) => (offer.status === 'expired' ? 1 : 0);
  return offers
    .filter((o) => !ids.has(o.id))
    .map((offer, index) => ({ offer, index, last: last(offer), score: score(offer), rank: rank(offer) }))
    .sort((a, b) => a.last - b.last || b.score - a.score || a.rank - b.rank || a.index - b.index)
    .map((x) => x.offer);
}

/** A oferta tem palavra em comum com alguma das que saem. */
export function sharesWord(offer: OfferSummary, leaving: readonly OfferSummary[]): boolean {
  const mine = new Set(words(offer.name));
  return leaving.some((o) => words(o.name).some((w) => mine.has(w)));
}
