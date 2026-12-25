// What a chip's Start and Dismiss do and show, for the card in a chat and the rows of the Chips page alike.
import { accountList, loadAccounts } from './account-list.js';
import { chipAccount } from './account-rules.js';
import { ChipAccountActions } from './chip-account.js';
import { useStore } from './hooks.js';
import { html, useEffect, useState } from './html.js';

// `run(action, folder, account, computer)` is what a press does, and resolves as postChip does. `fallback` is the account card for a chip the server has not
// stored, and `computer` is the one the card says it starts on.
export function useChipCard({ chip, fallback, folder, computer = chip?.computer, run }) {
  const [busy, setBusy] = useState('');
  const [pick, setPick] = useState(undefined);
  const [problem, setProblem] = useState('');
  const accounts = useStore(accountList, s => s.accounts);
  const status = chip?.status || 'open';
  // The card's account words come from the server: the chip's own, or for a card with no stored chip the default for this session. The account is the chip's, never the tool input's.
  const card = status === 'open' ? chip?.accountCard || (chip ? null : fallback) : null;
  const line = chipAccount({ card, accounts, named: chip?.account ?? null, pick });
  useEffect(() => { if (card) loadAccounts(); }, [!!card]);
  const signing = line?.state === 'signedOut' ? accounts?.find(a => a.id === line.id) : null;
  const failure = signing?.stage === 'failed' ? signing.problem || '' : '';
  const act = async action => {
    setBusy(action);
    setProblem('');
    const done = await run(action, folder, action === 'start' ? line?.post : undefined, computer ?? null);
    if (done !== true) setBusy('');
    if (typeof done === 'string') setProblem(done);
  };
  return { status, card, line, accounts, busy, problem: problem || failure, setPick, setProblem, act };
}

export function ChipButtons({ id, chip, folder, k, computer = chip?.computer }) {
  const { status, card, line, accounts, busy, setPick, setProblem, act } = k;
  if (status === 'started') return html`<a class="btn" data-variant="outline" href=${`#/s/${encodeURIComponent(chip.startedId)}`}>Open the session</a>`;
  if (status === 'dismissed') return html`<span class="quiet">Dismissed</span>`;
  return html`<button class="btn" type="button" data-chip="start" data-tool=${id} data-folder=${folder} disabled=${busy === 'start' || (line && !line.ok)} onClick=${() => act('start')}>${busy === 'start' && computer ? 'Starting' : 'Start session'}</button>
         ${line ? html`<${ChipAccountActions} line=${line} card=${card} accounts=${accounts} tool=${id} onPick=${setPick} onProblem=${setProblem} />` : null}
         <button class="btn" data-variant="ghost" type="button" data-chip="dismiss" data-tool=${id} disabled=${busy === 'dismiss'} onClick=${() => act('dismiss')}>Dismiss</button>`;
}
