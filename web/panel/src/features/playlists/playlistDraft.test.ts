import { playlistDetail } from '../../test/fixtures';
import {
  addTracks,
  anchoredOffers,
  removeAnchorsOf,
  replaceAnchorsOf,
  anchorsChanged,
  draftFrom,
  isDirty,
  moveItem,
  putAnchor,
  removeAnchor,
  removeItem,
  setShuffle,
  settingsChanged,
  startTimes,
  toAnchorsInput,
  toItemsInput,
} from './playlistDraft';

describe('playlistDraft', () => {
  const saved = playlistDetail();

  it('começa igual ao salvo', () => {
    expect(isDirty(draftFrom(saved), saved)).toBe(false);
  });

  it('reordenar mantém o id de cada item (as âncoras de ofertas apontam para ele)', () => {
    const moved = moveItem(draftFrom(saved), 'item-2', 'item-1');
    expect(toItemsInput(moved)).toEqual([
      { id: 'item-2', hash: 'h2' },
      { id: 'item-1', hash: 'h1' },
    ]);
    expect(isDirty(moved, saved)).toBe(true);
  });

  it('item novo vai sem id, e a mesma música pode entrar duas vezes', () => {
    const draft = addTracks(draftFrom(saved), [{ hash: 'h1', title: 'Evidências', artist: null, durationMs: 240_000 }]);
    expect(toItemsInput(draft).at(-1)).toEqual({ hash: 'h1' });
    expect(draft.items).toHaveLength(3);
  });

  it('remover e o tempo acumulado de cada música', () => {
    const draft = draftFrom(saved);
    expect(startTimes(draft.items)).toEqual([0, 240_000]);
    expect(removeItem(draft, 'item-1').items.map((i) => i.id)).toEqual(['item-2']);
  });

  it('nome e aleatório só contam como mudança de configuração', () => {
    const draft = { ...draftFrom(saved), name: '  Manhã  ' };
    expect(settingsChanged(draft, saved)).toBe(false);
    expect(settingsChanged({ ...draft, shuffle: true }, saved)).toBe(true);
  });

  describe('ofertas presas (âncoras)', () => {
    const anchored = playlistDetail({
      anchors: [
        {
          id: 7,
          offerId: 3,
          offerName: 'Picanha',
          playlistId: 1,
          playlistName: 'Manhã',
          itemId: 'item-2',
          position: 2,
          trackTitle: 'Fio de Cabelo',
          kind: 'anchorDuring',
          offsetMs: 80_000,
        },
      ],
    });

    it('reordenar não mexe na âncora; ajustar o tempo conta como mudança', () => {
      const draft = moveItem(draftFrom(anchored), 'item-2', 'item-1');
      expect(anchorsChanged(draft, anchored)).toBe(false);
      const moved = putAnchor(draft, { ...draft.anchors[0]!, offsetMs: 90_000 });
      expect(anchorsChanged(moved, anchored)).toBe(true);
      expect(isDirty(removeAnchor(draftFrom(anchored), 'ancora-7'), anchored)).toBe(true);
    });

    it('o tempo fica entre 0 e 5 s antes do fim da música', () => {
      const draft = putAnchor(draftFrom(saved), {
        offerId: 3,
        offerName: 'Picanha',
        itemKey: 'item-1',
        offsetMs: 999_000,
      });
      expect(draft.anchors[0]).toMatchObject({ itemKey: 'item-1', offsetMs: 235_000, kind: 'anchorDuring' });
      expect(putAnchor(draft, { ...draft.anchors[0]!, offsetMs: -10 }).anchors[0]!.offsetMs).toBe(0);
    });

    it('tirar a música solta a oferta presa a ela', () => {
      expect(removeItem(draftFrom(anchored), 'item-2').anchors).toEqual([]);
      expect(removeItem(draftFrom(anchored), 'item-1').anchors).toHaveLength(1);
    });

    it('ligar o aleatório solta todas as ofertas presas', () => {
      expect(setShuffle(draftFrom(anchored), true).anchors).toEqual([]);
    });

    it('âncora em música nova usa o id que o Hub deu ao salvar os itens', () => {
      let draft = addTracks(draftFrom(saved), [{ hash: 'h3', title: 'Nova', artist: null, durationMs: 100_000 }]);
      const newKey = draft.items[2]!.key;
      draft = putAnchor(draft, { offerId: 3, offerName: 'Picanha', itemKey: newKey, offsetMs: 10_000 });
      expect(anchorsChanged(draft, saved)).toBe(true);
      const savedItems = [
        ...saved.items,
        { id: 'item-3', hash: 'h3', title: 'Nova', artist: null, durationMs: 100_000 },
      ];
      expect(toAnchorsInput(draft, savedItems)).toEqual([
        { offerId: 3, itemId: 'item-3', offsetMs: 10_000, kind: 'anchorDuring' },
      ]);
    });
  });

  describe('ofertas presas em lote (D42)', () => {
    const point = (offerId: number, itemKey: string, offsetMs: number) => ({
      key: `k-${offerId}-${itemKey}-${offsetMs}`,
      offerId,
      offerName: `Oferta ${offerId}`,
      itemKey,
      kind: 'anchorDuring',
      offsetMs,
    });
    const base = {
      ...draftFrom(saved),
      anchors: [
        point(3, 'item-2', 5_000),
        point(5, 'item-1', 20_000),
        point(3, 'item-1', 10_000),
        point(7, 'item-2', 5_000),
      ],
    };

    it('lista uma linha por oferta, na ordem da playlist, com quantas músicas', () => {
      expect(anchoredOffers(base)).toEqual([
        { offerId: 3, offerName: 'Oferta 3', count: 2 },
        { offerId: 5, offerName: 'Oferta 5', count: 1 },
        { offerId: 7, offerName: 'Oferta 7', count: 1 },
      ]);
    });

    it('solta todas as marcadas de uma vez', () => {
      expect(removeAnchorsOf(base, [3, 7]).anchors.map((a) => a.offerId)).toEqual([5]);
    });

    it('troca no mesmo ponto pela oferta nova, solta ou já presa, sem duplicar', () => {
      const swapped = replaceAnchorsOf(base, [3], { id: 7, name: 'Picanha nova' });
      // No item-2 aos 5 s a 7 já estava: a 3 só sai.
      expect(swapped.anchors.map((a) => [a.offerId, a.itemKey, a.offsetMs])).toEqual([
        [5, 'item-1', 20_000],
        [7, 'item-1', 10_000],
        [7, 'item-2', 5_000],
      ]);
      expect(swapped.anchors.find((a) => a.itemKey === 'item-1' && a.offerId === 7)?.offerName).toBe('Picanha nova');

      const fresh = replaceAnchorsOf(base, [3, 5], { id: 9, name: 'Costela' });
      expect(fresh.anchors.filter((a) => a.offerId === 9)).toHaveLength(3);
      expect(replaceAnchorsOf(base, [3], { id: 3, name: 'x' })).toBe(base);
    });
  });
});
