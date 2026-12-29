// The card mailbox's UserPromptSubmit hook. It blocks every prompt, so a message there never starts a model turn.
// The prompt is read to its end first, or Claude Code could count a broken pipe as a failed hook and let it through.
process.stdin.resume();
process.stdin.on('end', () => process.stdout.write(JSON.stringify({ decision: 'block', reason: 'Card taken by GhostShell.' })));
