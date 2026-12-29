// Run with `npm test`. The list of sessions to tell after a restart, and the wakeup it counts.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { keepList, RESUME_NOTE, restartNote, takeList, wakeIn } from '../lib/resume.mjs';

const folder = () => fs.mkdtempSync(path.join(os.tmpdir(), 'capcom-resume-test-'));

test('the list is written for its owner alone, and only when it changes', () => {
  const dir = folder();
  const file = path.join(dir, 'resume.json');
  const keep = keepList(file);
  keep([{ id: 'a', jobs: [] }]);
  assert.equal(fs.readFileSync(file, 'utf8'), '[{"id":"a","jobs":[]}]');
  assert.equal(fs.statSync(file).mode & 0o777, 0o600);
  fs.unlinkSync(file);
  keep([{ id: 'a', jobs: [] }]);
  assert.ok(!fs.existsSync(file), 'the same list is not written again');
  keep([]);
  assert.equal(fs.readFileSync(file, 'utf8'), '[]');
  assert.deepEqual(fs.readdirSync(dir), ['resume.json'], 'no temporary file is left');
});

test('a list that cannot be written is logged and not thrown, and is tried again', t => {
  const logged = t.mock.method(console, 'error', () => {});
  const file = path.join(folder(), 'gone', 'resume.json');
  const keep = keepList(file);
  keep(['a']);
  assert.equal(logged.mock.callCount(), 1);
  fs.mkdirSync(path.dirname(file));
  keep(['a']);
  assert.equal(fs.readFileSync(file, 'utf8'), '["a"]');
});

test('taking the list removes it and drops anything that is not a session id', t => {
  t.mock.method(console, 'error', () => {});
  const file = path.join(folder(), 'resume.json');
  const take = text => {
    fs.writeFileSync(file, text);
    const got = takeList(file);
    assert.ok(!fs.existsSync(file), 'the file is removed');
    return got;
  };
  assert.deepEqual(takeList(file), [], 'no file');
  const bare = id => ({ id, jobs: [] });
  assert.deepEqual(take('["a-1","b_2",3,null,"../c","d e","","' + 'x'.repeat(201) + '"]'), [bare('a-1'), bare('b_2')], 'the form from before jobs were listed');
  assert.deepEqual(take(JSON.stringify([{ id: 'a', jobs: ['Watch', 3, null] }, { id: 'b' }, { id: '../c', jobs: [] }, { jobs: ['x'] }])), [{ id: 'a', jobs: ['Watch'] }, bare('b')]);
  assert.deepEqual(take('{"a":1}'), []);
  assert.deepEqual(take('not json'), []);
  assert.equal(take(JSON.stringify(Array.from({ length: 600 }, (_, i) => `s${i}`))).length, 500);
});

test('the note names the background jobs that were lost, and names none when none was', () => {
  assert.equal(restartNote([]), RESUME_NOTE);
  assert.equal(restartNote(['Watch the deploy']), `${RESUME_NOTE}\nThe background job it lost was:\n- Watch the deploy`);
  assert.equal(restartNote(['a', 'b\nc']), `${RESUME_NOTE}\nThe background jobs it lost were:\n- a\n- b c`);
});

test('a ScheduleWakeup call is due after its delay, kept between 60 and 3600 seconds, and a stop clears it', () => {
  const call = input => [{ type: 'text', text: 'Waiting.' }, { type: 'tool_use', name: 'ScheduleWakeup', input }];
  assert.equal(wakeIn(call({ delaySeconds: 1200 }), 1000), 1_201_000);
  assert.equal(wakeIn(call({ delaySeconds: 5 }), 1000), 61_000);
  assert.equal(wakeIn(call({ delaySeconds: 86_400 }), 1000), 3_601_000);
  assert.equal(wakeIn(call({ stop: true }), 1000), 0);
  assert.equal(wakeIn(call({ delaySeconds: 'soon' }), 1000), null);
  assert.equal(wakeIn([{ type: 'tool_use', name: 'Bash', input: { delaySeconds: 60 } }], 1000), null);
  assert.equal(wakeIn('plain text', 1000), null);
});
