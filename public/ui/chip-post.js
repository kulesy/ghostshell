// Start and Dismiss for a chip, with no page code in it, so a chat's controller can post them and node can run that controller.
import { api } from './api.js';

// Posts Start or Dismiss for a chip, with the folder, account and computer the owner checked. `keep(chip, conflict)` takes the chip the server settled, and `conflict` is
// true when it was already settled somewhere else. A start that would now run somewhere else than `computer`, null for this Mac, is refused, and `redraw` then loads
// the card again. Resolves true when the chip has moved on, false when the press failed after `notice` said why, and the server's words when it refused the
// account posted, which the card shows itself. When the linked computer is offline, `offline(mac, changed)` asks whether to start on this Mac instead, and
// resolves with the folder and account it showed, which are what the retry posts.
export async function postChip(action, chip, folder, account, hooks) {
  const { sessionId, toolUseId, title, tldr, prompt, cwd, model, effort } = chip;
  const { keep, refresh, notice, offline, here, computer, redraw } = hooks;
  try {
    const r = await api(`api/chips/${action}`, { sessionId, toolUseId, title, tldr, prompt, cwd, confirmCwd: folder, confirmComputer: computer, model, effort, ...account, ...(here && { here }) });
    keep(r.chip, false);
    refresh();
    return true;
  } catch (err) {
    const { offline: mac, chip: settled, moved } = err.data ?? {};
    if (moved) await redraw?.();
    if (settled) keep(settled, true);
    if (mac && offline) {
      const use = await offline(mac, !!here);
      return use ? postChip(action, chip, use.folder, use.account, { ...hooks, here: true }) : false;
    }
    if (settled && settled.status !== 'open') return true;
    // A card for a linked computer shows no account line to put the words under, so a start brought here, or one that moved, says them in a notice.
    if ((settled || account) && !here && !moved) return err.message;
    notice(err.message);
    return false;
  }
}
