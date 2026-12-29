// The Chips page: every task a session suggested that is still waiting, grouped by the session that made it, with Start and Dismiss on each.
// A row shares its checks and buttons with the card in a chat.
import { HOME } from './env.js';
import { clip, pre, tilde } from './format.js';
import { useDocumentTitle } from './hooks.js';
import { html } from './html.js';
import { ChipAccountLine } from './chip-account.js';
import { ChipButtons, useChipCard } from './chip-card.js';
import { postChip } from './chip-post.js';
import { askHere } from './computers.js';
import { chevron } from './form-parts.js';
import { ageWords, countWords, groupChips, opensWords, supportsChips } from './chips-rules.js';
import { effortName, modelName } from './model-rules.js';
import { say } from './toast.js';

function ChipRow({ chip, refresh }) {
  const folder = chip.cwd || '';
  const run = async (action, at, account, computer) => {
    const done = await postChip(action, chip, at, account, {
      computer,
      keep: (saved, conflict) => { if (conflict) return refresh(); say(action === 'start' ? `Started “${chip.title}”.` : `Dismissed “${chip.title}”.`, saved?.startedId ? { action: { label: 'Open', onClick: () => { location.hash = `#/s/${encodeURIComponent(saved.startedId)}`; } } } : undefined); },
      refresh,
      notice: text => say(text, { problem: true }),
      offline: askHere,
    });
    return done;
  };
  const k = useChipCard({ chip, folder, run });
  return html`<li class="chip-row" data-chip-row=${chip.toolUseId}>
    <div class="chip-row-info">
      <div class="chip-row-head"><h4 class="chip-row-title">${chip.title || 'Untitled task'}</h4><span class="chip-row-age">${ageWords(chip.at)}</span></div>
      ${chip.tldr ? html`<p class="chip-row-tldr">${chip.tldr}</p>` : null}
      <p class="chip-row-meta">${chip.computer ? `Starts on ${chip.computer}` : `Starts in ${tilde(folder, HOME) || 'the session folder'}${chip.model ? ` on ${modelName(chip.model)}` : ''}${chip.effort ? ` at ${effortName(chip.effort)} effort` : ''}`}</p>
      ${chip.opensIn ? html`<p class="chip-row-meta">${opensWords(chip.opensIn)}</p>` : null}
      ${k.line ? html`<${ChipAccountLine} line=${k.line} problem=${k.problem} />` : null}
      ${chip.prompt ? html`<details class="chip-row-prompt"><summary>Prompt</summary><pre class="tool-io chip-prompt">${pre(clip(chip.prompt, 60))}</pre></details>` : null}
    </div>
    <div class="chip-row-actions"><${ChipButtons} id=${chip.toolUseId} chip=${chip} folder=${folder} k=${k} /></div>
  </li>`;
}

function Group({ group, refresh }) {
  const heading = group.id
    ? html`<a href=${`#/s/${encodeURIComponent(group.id)}`}>${group.title}</a>`
    : html`<span>${group.title}</span>`;
  return html`<section class="chips-group" data-gone=${group.gone ? 'true' : undefined} aria-label=${group.title}>
    <h3 class="chips-group-head">${heading}<span class="chips-group-count">${group.chips.length}</span></h3>
    <ul class="chip-rows">${group.chips.map(c => html`<${ChipRow} key=${c.toolUseId} chip=${c} refresh=${refresh} />`)}</ul>
  </section>`;
}

export function ChipsPane({ ix, chips, error, reload, refresh }) {
  useDocumentTitle(`${chips?.length ? `(${chips.length}) ` : ''}Chips · GhostShell`);
  if (ix && !supportsChips(ix)) return html`<section class="session"><div class="routines-body"><div class="routines-inner"><p class="routines-failure" role="alert">This GhostShell does not have the Chips page.</p></div></div></section>`;
  const groups = chips ? groupChips(chips) : null;
  return html`<section class="session" id="chips">
    <header class="chat-head">
      <a class="btn back" data-variant="ghost" data-size="sm" href="#/" aria-label="Back to sessions">${chevron()}Sessions</a>
      <div class="chat-title"><h2>Chips</h2>${chips?.length ? html`<span class="chips-total">${countWords(chips.length)}</span>` : null}</div>
    </header>
    <div class="routines-body chips-body">
      <div class="routines-inner chips-inner">
        ${groups
          ? groups.length
            ? groups.map(g => html`<${Group} key=${g.key} group=${g} refresh=${refresh} />`)
            : html`<div class="routine-none"><p>No chips waiting.</p><p class="quiet">A chip is a task a session suggests. It shows here until you start it or dismiss it.</p></div>`
          : error
            ? html`<div class="routine-none"><p class="routines-failure" role="alert">Could not load chips: ${error}</p><button class="btn" data-variant="outline" data-size="sm" type="button" onClick=${reload}>Try again</button></div>`
            : html`<p class="quiet">Loading chips</p>`}
      </div>
    </div>
  </section>`;
}
