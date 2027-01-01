// Run with `npm test`. The choices apple/scripts/phone.mjs makes before it builds or installs anything.
import test from 'node:test';
import assert from 'node:assert/strict';
import { decide, deviceProblem, failure, ownProfiles, parseXcconfig, profileDue, redact, unrenewed, watchProfileProblem } from '../apple/scripts/phone.mjs';

test('settings are read past comments, and a blank value counts as unset', () => {
  const text = '// Local signing. See apple/README.md.\nDEVELOPMENT_TEAM = TEAM000000 // mine\n\nGHOSTSHELL_PHONE_DEVICE=UDID-1\nGHOSTSHELL_IPHONE_ENTITLEMENTS =\n';
  assert.deepEqual(parseXcconfig(text), { DEVELOPMENT_TEAM: 'TEAM000000', GHOSTSHELL_PHONE_DEVICE: 'UDID-1' });
});

const now = Date.parse('2030-01-10T00:00:00Z');
const inDays = days => new Date(now + days * 86_400_000).toISOString();
const pick = given => decide({ installedAt: inDays(-1), expiresAt: inDays(6), changed: false, now, force: false, ...given });

test('an install is due on a change under apple/, with under 2 days left on the profile, or when forced', () => {
  assert.equal(pick({}), 'current');
  assert.equal(pick({ changed: true }), 'install');
  assert.equal(pick({ expiresAt: inDays(1.9) }), 'install');
  assert.equal(pick({ expiresAt: inDays(2.1), installedAt: inDays(-5.5) }), 'current');
  assert.equal(pick({ installedAt: undefined, expiresAt: undefined, changed: true }), 'install');
  assert.equal(pick({ force: true }), 'install');
});

test('with no expiry known, the install date decides: due after 5 days', () => {
  const unknown = given => pick({ expiresAt: undefined, ...given });
  assert.equal(unknown({}), 'current');
  assert.equal(unknown({ installedAt: inDays(-5.5) }), 'install');
});

test('the cached profiles set aside are the ones for the app and what it embeds, when its profile is due', () => {
  const profile = (file, bundle) => ({ file, appId: `TEAM000000.${bundle}` });
  const cached = [profile('app', 'com.kulesy.ghostshell.iphone'), profile('watch', 'com.kulesy.ghostshell.iphone.watchkitapp'),
    profile('lookalike', 'com.kulesy.ghostshell.iphonex'), profile('other', 'com.example.app'), { file: 'unread', appId: '' }];
  assert.deepEqual(ownProfiles(cached), ['app', 'watch']);
  assert.equal(profileDue({ expiresAt: inDays(1.9), installedAt: inDays(-1), now }), true);
  assert.equal(profileDue({ expiresAt: inDays(6), installedAt: inDays(-1), now }), false);
});

test('a reinstall due on expiry that gets no later date is reported', () => {
  const message = `signing profile did not renew, expires ${inDays(1)}`;
  assert.equal(unrenewed(inDays(1), inDays(1), now), message);
  assert.equal(unrenewed(inDays(1), inDays(7), now), '');
  assert.equal(unrenewed(inDays(4), inDays(4), now), '');
  assert.equal(unrenewed(undefined, inDays(1), now), '');
  assert.equal(unrenewed(inDays(1), null, now), '');
});

test('a device is in reach unless it is missing, unpaired or unavailable, in either shape devicectl prints', () => {
  const old = tunnelState => [{ hardwareProperties: { udid: 'UDID-1' }, connectionProperties: { pairingState: 'paired', tunnelState } }];
  assert.equal(deviceProblem(old('connected'), 'UDID-1'), '');
  assert.equal(deviceProblem(old('disconnected'), 'UDID-1'), '');
  assert.equal(deviceProblem(old('unavailable'), 'UDID-1'), 'connection state unavailable');
  assert.equal(deviceProblem(old('connected'), 'UDID-2'), 'not in the device list');
  const current = state => [{ properties: { hardware: { udid: 'UDID-1' }, connection: { pairingState: 'paired', state } } }];
  assert.equal(deviceProblem(current('connected'), 'UDID-1'), '');
  assert.equal(deviceProblem(current('unavailable'), 'UDID-1'), 'connection state unavailable');
});

test('a failure keeps its error lines with the ids hidden', () => {
  const output = 'note: building\nerror: No profile for TEAM000000 on UDID-1\nerror: No profile for TEAM000000 on UDID-1\n** BUILD FAILED **\n';
  assert.equal(failure(redact(output, { team: 'TEAM000000', device: 'UDID-1' })), 'error: No profile for <team> on <device>');
  assert.equal(failure('one\ntwo\n'), 'two');
});

test('a current phone leaves the watch due when it is behind on the commit or older than a re-sign', () => {
  const watch = given => pick({ watch: 'UDID-W', installedCommit: 'b', watchCommit: 'b', watchInstalledAt: inDays(-1), ...given });
  assert.equal(watch({}), 'current');
  assert.equal(watch({ watchCommit: 'a' }), 'watch');
  assert.equal(watch({ watchInstalledAt: inDays(-2) }), 'watch');
  assert.equal(watch({ watchCommit: undefined, watchInstalledAt: undefined }), 'watch');
  assert.equal(watch({ watchCommit: 'a', changed: true }), 'install');
  assert.equal(watch({ watch: undefined, watchCommit: 'a', watchInstalledAt: undefined }), 'current');
});

test('the watch app goes on only when its signing profile lists the watch', () => {
  assert.equal(watchProfileProblem(['UDID-1', 'UDID-W'], 'UDID-W'), '');
  assert.equal(watchProfileProblem(['UDID-1'], 'UDID-W'), "the watch app's signing profile doesn't list the watch");
  assert.equal(watchProfileProblem(null, 'UDID-W'), "can't read the watch app's signing profile");
  assert.equal(watchProfileProblem(null, undefined), '');
});

test('the watch id is hidden too', () => {
  assert.equal(redact('TEAM000000 UDID-1 UDID-W', { team: 'TEAM000000', device: 'UDID-1', watch: 'UDID-W' }), '<team> <device> <watch>');
});
