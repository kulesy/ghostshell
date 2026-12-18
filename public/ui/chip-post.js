// Start and Dismiss for a chip, with no page code in it, so a chat's controller can post them and node can run that controller.
import { api } from './api.js';

// Posts Start or Dismiss for a chip, with the folder and account the owner checked. `keep(chip, conflict)` takes the chip the server settled, and `conflict` is true when
// it was already settled somewhere else. Resolves true when the chip has moved on, false when the press failed after `notice` said why, and the server's words when it
// refused the account posted, which the card shows itself.
export async function postChip(action, { sessionId, toolUseId, title, tldr, prompt, cwd, model, effort }, folder, account, { keep, refresh, notice }) {
  try {
    const r = await api(`api/chips/${action}`, { sessionId, toolUseId, title, tldr, prompt, cwd, confirmCwd: folder, model, effort, ...account });
    keep(r.chip, false);
    refresh();
    return true;
  } catch (err) {
    if (err.data?.chip) { keep(err.data.chip, true); return err.data.chip.status === 'open' ? err.message : true; }
    if (account) return err.message;
    notice(err.message);
    return false;
  }
}
