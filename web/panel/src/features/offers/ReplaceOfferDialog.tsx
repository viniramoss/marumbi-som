import { useMemo, useState, type ReactNode } from 'react';
import { Megaphone, Search } from 'lucide-react';
import type { OfferSummary } from '../../api/types';
import { Modal } from '../../components/Modal';
import { Badge, Button, EmptyState } from '../../components/ui';
import { formatDuration } from '../../lib/format';
import { offerStatus } from './offerDraft';
import { plain, replacementCandidates, sharesWord } from './replacement';

/**
 * Escolher a oferta que fica no lugar das que saem (D42). Serve para a tela Ofertas (todas as playlists) e para o
 * editor da playlist (só aquela). A nova pode já estar presa em outro ponto ou ainda não estar presa em nada.
 */
export function ReplaceOfferDialog({
  leaving,
  offers,
  busy = false,
  where,
  placedText,
  confirmLabel,
  children,
  onCancel,
  onApply,
}: {
  leaving: OfferSummary[];
  offers: OfferSummary[];
  busy?: boolean;
  /** "em todas as playlists" ou "nesta playlist". */
  where: string;
  /** Onde a oferta candidata já está presa, ou nulo se em nenhum lugar. */
  placedText: (offer: OfferSummary) => string | null;
  confirmLabel: string;
  /** Opções extras, abaixo da lista (ex.: desativar as antigas). */
  children?: ReactNode;
  onCancel: () => void;
  onApply: (offer: OfferSummary) => void;
}) {
  const [query, setQuery] = useState('');
  const candidates = useMemo(() => replacementCandidates(offers, leaving), [offers, leaving]);
  const [pickedId, setPickedId] = useState<number | null>(() => {
    const first = candidates[0];
    // Só pré-marca quando o nome é parecido; senão o usuário escolhe.
    return first && first.status !== 'expired' && sharesWord(first, leaving) ? first.id : null;
  });
  const needle = plain(query.trim());
  const shown = needle ? candidates.filter((o) => plain(o.name).includes(needle)) : candidates;
  const picked = candidates.find((o) => o.id === pickedId) ?? null;
  const names = leaving.map((o) => `"${o.name}"`).join(', ');

  return (
    <Modal
      title={leaving.length === 1 ? 'Trocar a oferta presa' : `Trocar ${leaving.length} ofertas presas`}
      onClose={onCancel}
      wide
      footer={
        <>
          <Button variant="secondary" onClick={onCancel} disabled={busy}>
            Cancelar
          </Button>
          <Button variant="primary" busy={busy} disabled={!picked} onClick={() => picked && onApply(picked)}>
            {picked ? `${confirmLabel} por "${picked.name}"` : confirmLabel}
          </Button>
        </>
      }
    >
      <div className="space-y-3">
        <p className="text-sm text-stone-600">
          Onde {leaving.length === 1 ? 'estiver' : 'estiverem'} {names} {where}, entra a oferta escolhida abaixo, na
          mesma música e no mesmo tempo. Se a nova já estiver presa no mesmo ponto, a antiga só sai.
        </p>
        <label className="relative block">
          <span className="sr-only">Procurar oferta</span>
          <Search className="pointer-events-none absolute top-2.5 left-3 size-4 text-stone-400" aria-hidden />
          <input
            type="search"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder="Procurar pelo nome"
            className="block w-full rounded-lg border-0 bg-white py-2 pr-3 pl-9 text-sm shadow-sm ring-1 ring-stone-300 placeholder:text-stone-400 focus:ring-2 focus:ring-brand-600 focus:outline-none"
          />
        </label>
        {shown.length === 0 ? (
          <EmptyState icon={<Megaphone className="size-8" />} title="Nenhuma oferta com esse nome" />
        ) : (
          <ul role="radiogroup" aria-label="Oferta nova" className="max-h-80 space-y-1.5 overflow-y-auto p-0.5">
            {shown.map((offer) => {
              const status = offerStatus(offer);
              const placed = placedText(offer);
              const active = offer.id === pickedId;
              return (
                <li key={offer.id}>
                  <button
                    type="button"
                    role="radio"
                    aria-checked={active}
                    onClick={() => setPickedId(offer.id)}
                    className={`flex w-full items-center gap-3 rounded-lg px-3 py-2.5 text-left text-sm ring-1 transition-colors ${
                      active ? 'bg-brand-50 ring-2 ring-brand-500' : 'bg-white ring-stone-200 hover:bg-stone-50'
                    }`}
                  >
                    <span
                      aria-hidden
                      className={`size-4 shrink-0 rounded-full ring-1 ${active ? 'bg-brand-700 ring-4 ring-brand-200 ring-inset' : 'bg-white ring-stone-300'}`}
                    />
                    <span className="min-w-0 flex-1">
                      <span className="block truncate font-medium text-stone-900">{offer.name}</span>
                      <span className="mt-0.5 flex flex-wrap items-center gap-1.5 text-xs text-stone-500">
                        <Badge tone={status.tone}>{status.label}</Badge>
                        <span className="tabular-nums">{formatDuration(offer.durationMs)}</span>
                        <span>· {placed ?? 'ainda não está presa'}</span>
                      </span>
                    </span>
                  </button>
                </li>
              );
            })}
          </ul>
        )}
        {picked?.status === 'expired' && (
          <p className="rounded-lg bg-amber-50 px-3 py-2 text-sm text-amber-900 ring-1 ring-amber-200">
            "{picked.name}" está vencida e não vai tocar. Prorrogue em Ofertas depois de trocar.
          </p>
        )}
        {children}
      </div>
    </Modal>
  );
}
