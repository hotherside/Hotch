import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync, mkdirSync, writeFileSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {execFileSync} from 'node:child_process';

test('CLI reads Codex approval state and discovers an older resumed rollout', () => {
    const home = mkdtempSync(join(tmpdir(), 'hotch-cli-test-'));
    try {
        const bin = join(home, '.local/bin');
        mkdirSync(bin, {recursive: true});
        const thread = {id: 'server-thread', name: 'Approval fixture', updatedAt: 100,
            status: {type: 'active', activeFlags: ['waitingOnApproval']}};
        writeFileSync(join(bin, 'codex'), `#!/bin/sh
while IFS= read -r line; do
  case "$line" in
    *'"method":"initialize"'*) printf '%s\\n' '{"id":1,"result":{}}' ;;
    *'"method":"thread/list"'*) printf '%s\\n' '${JSON.stringify({id: 2, result: {data: [thread]}})}' ;;
  esac
done
`, {mode: 0o755});
        const dir = join(home, '.codex/sessions/2024/01/01');
        mkdirSync(dir, {recursive: true});
        writeFileSync(join(dir, 'rollout-old-00000000-0000-0000-0000-000000000001.jsonl'),
            '{"type":"event_msg","payload":{"type":"task_complete"}}\n');
        const binary = fileURLToPath(new URL('../target/release/hotch', import.meta.url));
        const result = JSON.parse(execFileSync(binary, ['sessions', '--json'], {
            env: {...process.env, HOME: home, XDG_CONFIG_HOME: join(home, '.config'), PATH: bin}, timeout: 10000, encoding: 'utf8',
        }));
        assert.equal(result.sessions.length, 2);
        assert.equal(result.sessions[0].activity, 'needs input');
        assert.equal(result.sessions[0].waitingFor, 'approval');
        assert.equal(result.sessions[1].activity, 'waiting');
    } finally {
        rmSync(home, {recursive: true, force: true});
    }
});

test('CLI reads Gemini usage and Antigravity sessions from agy', () => {
    const home = mkdtempSync(join(tmpdir(), 'hotch-agy-cli-test-'));
    try {
        const bin = join(home, '.local/bin');
        mkdirSync(bin, {recursive: true});
        const usageJson = JSON.stringify({
            status: 'SUCCESS',
            command: {
                name: 'usage',
                data: {
                    groups: [
                        {
                            name: 'Gemini Models',
                            buckets: [
                                {id: 'gemini-weekly', window: 'weekly', remaining_fraction: 0.92, reset_time: '2026-12-15T00:00:00Z'},
                                {id: 'gemini-5h', window: '5h', remaining_fraction: 0.85, reset_time: '2026-12-08T10:00:00Z'},
                            ],
                        },
                    ],
                },
            },
        });
        const activeId = '11111111-2222-3333-4444-555555555555';
        const convDir = join(home, '.gemini/antigravity-cli/conversations');
        mkdirSync(convDir, {recursive: true});
        writeFileSync(join(convDir, `${activeId}.db-wal`), '');
        writeFileSync(join(bin, 'agy'), `#!/bin/sh
[ -z "$ANTIGRAVITY_SESSION_ID$GEMINI_API_KEY$GOOGLE_API_KEY" ] || exit 42
if [ "$*" = "usage --json" ]; then
  printf '%s\\n' '${usageJson}'
elif [ "$*" = "conversations list --limit 0 --sort age" ]; then
  [ "$TZ" = "UTC" ] || exit 43
  printf 'ID                                    SIZE   MODIFIED          STATUS  TITLE\\n'
  printf '%s  12KB   2026-01-01 00:00  active  Gemini fixture\\n' '${activeId}'
fi
`, {mode: 0o755});
        const binary = fileURLToPath(new URL('../target/release/hotch', import.meta.url));
        const env = {...process.env, HOME: home, XDG_CONFIG_HOME: join(home, '.config'), PATH: bin};
        Object.assign(env, {ANTIGRAVITY_SESSION_ID: 'test', GEMINI_API_KEY: 'test', GOOGLE_API_KEY: 'test'});
        execFileSync(binary, ['settings', 'set', 'providers', '["gemini"]'], {env, timeout: 10000});
        const usage = JSON.parse(execFileSync(binary, ['usage', '--json'], {env, timeout: 10000, encoding: 'utf8'}));
        assert.equal(usage.usage.length, 1);
        assert.equal(usage.usage[0].provider, 'gemini');
        assert.deepEqual(usage.usage[0].windows.map(w => w.label), ['Session', 'Week']);
        assert.equal(Math.round(usage.usage[0].windows[0].percent), 15);
        assert.equal(Math.round(usage.usage[0].windows[1].percent), 8);

        const sessions = JSON.parse(execFileSync(binary, ['sessions', '--json'], {env, timeout: 10000, encoding: 'utf8'}));
        assert.equal(sessions.sessions.length, 1);
        assert.equal(sessions.sessions[0].provider, 'gemini');
        assert.equal(sessions.sessions[0].name, 'Gemini fixture');
        assert.equal(sessions.sessions[0].activity, 'working');
    } finally {
        rmSync(home, {recursive: true, force: true});
    }
});
