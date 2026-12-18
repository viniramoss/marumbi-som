import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { render, screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { createMemoryRouter, RouterProvider } from 'react-router';
import { keys } from '../../api/queries';
import type { OfferSummary, PlaylistDetail } from '../../api/types';
import { ToastProvider } from '../../components/Toasts';
import { playlistDetail } from '../../test/fixtures';
import { PlaylistEditorPage } from './PlaylistEditorPage';

function offer(id: number, name: string, overrides: Partial<OfferSummary> = {}): OfferSummary {
  return {
    id,
    key: `of-${id}`,
    name,
    audioHash: `a${id}`,
    durationMs: 12_000,
    validFrom: '2026-10-23T13:00:00Z',
    validUntil: '2099-10-30T02:59:00Z',
    duckLevel: 30,
    enabled: true,
    storeIds: [],
    status: 'live',
    expiresSoon: false,
    ruleCount: 0,
    anchorCount: 0,
    plays7d: 0,
    updatedAt: '2026-10-23T13:00:00Z',
    ...overrides,
  };
}

const anchor = (id: number, offerId: number, offerName: string, itemId: string, offsetMs: number) => ({
  id,
  offerId,
  offerName,
  playlistId: 1,
  playlistName: 'Manhã',
  itemId,
  position: itemId === 'item-1' ? 0 : 1,
  trackTitle: '',
  kind: 'anchorDuring',
  offsetMs,
});

function renderEditor(playlist: PlaylistDetail, offers: OfferSummary[]) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: Infinity } } });
  client.setQueryData(keys.playlist(1), playlist);
  client.setQueryData(keys.offers, offers);
  client.setQueryData(keys.stores, []);
  const router = createMemoryRouter([{ path: '/playlists/:id', element: <PlaylistEditorPage /> }], {
    initialEntries: ['/playlists/1'],
  });
  render(
    <QueryClientProvider client={client}>
      <ToastProvider>
        <RouterProvider router={router} />
      </ToastProvider>
    </QueryClientProvider>,
  );
}

describe('PlaylistEditorPage, ofertas presas em lote (D42)', () => {
  const offers = [
    offer(3, 'Picanha R$ 59,90'),
    offer(4, 'Costela', { status: 'expired' }),
    offer(5, 'Picanha R$ 54,90'),
    offer(6, 'Horário'),
  ];
  const playlist = playlistDetail({
    anchors: [
      anchor(1, 3, 'Picanha R$ 59,90', 'item-1', 10_000),
      anchor(2, 3, 'Picanha R$ 59,90', 'item-2', 20_000),
      anchor(3, 4, 'Costela', 'item-1', 30_000),
      anchor(4, 6, 'Horário', 'item-2', 40_000),
    ],
  });

  it('troca a oferta marcada pela nova nas músicas da playlist, só no rascunho', async () => {
    const user = userEvent.setup();
    renderEditor(playlist, offers);
    const card = screen.getByRole('list', { name: 'Ofertas presas nesta playlist' });
    expect(within(card).getByText('em 2 músicas')).toBeInTheDocument();

    await user.click(within(card).getByLabelText('Marcar Picanha R$ 59,90'));
    await user.click(screen.getByRole('button', { name: 'Trocar por…' }));
    const dialog = screen.getByRole('dialog', { name: 'Trocar a oferta presa' });
    expect(within(dialog).getByRole('radio', { name: /Horário/ })).toHaveTextContent(
      'presa em 1 música desta playlist',
    );
    await user.click(within(dialog).getByRole('button', { name: 'Trocar por "Picanha R$ 54,90"' }));

    expect(screen.queryByRole('dialog')).not.toBeInTheDocument();
    expect(within(card).queryByText('Picanha R$ 59,90')).not.toBeInTheDocument();
    expect(within(card).getByLabelText('Marcar Picanha R$ 54,90')).not.toBeChecked();
    expect(screen.getByText(/alterações não salvas/)).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Salvar e publicar' })).toBeEnabled();
  });

  it('marca as que não tocam e solta todas de uma vez', async () => {
    const user = userEvent.setup();
    renderEditor(playlist, offers);

    await user.click(screen.getByRole('button', { name: 'Marcar a que não toca' }));
    expect(screen.getByLabelText('Marcar Costela')).toBeChecked();
    await user.click(screen.getByLabelText('Marcar Horário'));
    await user.click(screen.getByRole('button', { name: 'Soltar' }));

    expect(screen.queryByLabelText('Marcar Costela')).not.toBeInTheDocument();
    expect(screen.queryByLabelText('Marcar Horário')).not.toBeInTheDocument();
    expect(screen.getByLabelText('Marcar Picanha R$ 59,90')).toBeInTheDocument();
    expect(await screen.findByText(/2 ofertas soltas/)).toBeInTheDocument();
  });
});
