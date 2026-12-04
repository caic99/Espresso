#!/usr/bin/env python3
"""Exercise the built CLI and its real IOKit assertions. Never requests sleep."""
import concurrent.futures
import os
import pty
import select
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import time
import unittest

BINARY = str(Path(sys.argv.pop(1) if len(sys.argv) > 1 else '.build/debug/espresso').resolve())


class CLIIntegration(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix='espresso-test-', dir='/tmp')
        self.env = dict(os.environ, ESPRESSO_RUNTIME_DIR=self.directory.name)
        self.ids = set()
        self.processes = []

    def cli(self, *args, expected=0):
        result = subprocess.run([BINARY, *args], env=self.env, capture_output=True,
                                text=True, timeout=10)
        self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
        return result.stdout

    def wait_for(self, condition):
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            if condition():
                return
            time.sleep(0.04)
        self.fail('Timed out waiting for session transition')

    def held(self, name):
        result = subprocess.run(['/usr/bin/pmset', '-g', 'assertions'],
                                capture_output=True, text=True, check=True)
        return f'Espresso CLI session: {name}' in result.stdout

    def process_exited(self, pid):
        result = subprocess.run(['/bin/ps', '-p', str(pid), '-o', 'stat='],
                                capture_output=True, text=True)
        return result.returncode != 0 or result.stdout.strip().startswith('Z')

    def launch_run(self, name, *command):
        self.ids.add(name)
        process = subprocess.Popen([BINARY, 'run', '--id', name, '--', *command],
                                   env=self.env, stdout=subprocess.PIPE,
                                   stderr=subprocess.PIPE, text=True)
        self.processes.append(process)
        self.wait_for(lambda: f'{name}: active' in self.cli('status'))
        return process

    def tearDown(self):
        for name in self.ids:
            subprocess.run([BINARY, 'stop', '--id', name], env=self.env,
                           capture_output=True, timeout=10)
        for process in self.processes:
            if process.poll() is None:
                process.kill()
            process.communicate(timeout=10)
        self.directory.cleanup()

    def test_hook_lifecycle_changes_real_assertions(self):
        self.ids.add('hook')
        self.assertIn('No CLI sessions', self.cli('status'))
        self.cli('start', '--id', 'hook')
        self.assertTrue(self.held('hook'))
        self.cli('start', '--id', 'hook', expected=1)
        self.cli('stop', '--id', 'hook')
        self.assertFalse(self.held('hook'))
        self.cli('stop', '--id', 'hook')

    def test_run_preserves_arguments_output_exit_status_and_cleans_up(self):
        result = subprocess.run([BINARY, 'run', '--', '/bin/sh', '-c',
                                 'printf "%s" "$1"; exit 17', 'sh', 'hello world'],
                                env=self.env, capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 17, result.stderr)
        self.assertEqual(result.stdout, 'hello world')
        self.assertIn('No CLI sessions', self.cli('status'))

    def test_stop_ends_run_and_releases_assertion(self):
        process = self.launch_run('job', '/bin/sleep', '120')
        self.cli('stop', '--id', 'job')
        process.communicate(timeout=8)
        self.assertEqual(process.returncode, 143)
        self.assertFalse(self.held('job'))

    def test_removed_commands_do_not_change_running_session(self):
        self.ids.add('simple')
        self.cli('start', '--id', 'simple')
        for command in ['activate', 'deactivate']:
            self.cli(command, '--id', 'simple', expected=2)
            self.assertTrue(self.held('simple'))
        self.assertIn('simple: active', self.cli('status'))

    def test_signal_releases_assertion_and_reaches_child_group(self):
        child_file = Path(self.directory.name) / 'child-pid'
        process = self.launch_run('signal', '/bin/sh', '-c',
                                 'sleep 120 & echo $! > "$1"; wait', 'sh', str(child_file))
        self.wait_for(child_file.exists)
        child_pid = int(child_file.read_text())
        process.send_signal(signal.SIGTERM)
        process.communicate(timeout=8)
        self.assertEqual(process.returncode, 143)
        self.assertFalse(self.held('signal'))
        result = subprocess.run(['/bin/ps', '-p', str(child_pid), '-o', 'stat='],
                                capture_output=True, text=True)
        self.assertTrue(result.returncode != 0 or result.stdout.strip().startswith('Z'),
                        f'Child survived cancellation: {child_pid}')

    def test_crash_recovery_and_independent_sessions(self):
        self.ids.update(['one', 'two'])
        self.cli('start', '--id', 'one')
        self.cli('start', '--id', 'two')
        status = self.cli('status', '--id', 'one')
        pid = int(re.search(r'pid=(\d+)', status).group(1))
        os.kill(pid, signal.SIGKILL)
        self.wait_for(lambda: not self.held('one'))
        self.cli('start', '--id', 'one')
        self.cli('stop', '--id', 'one')
        self.assertTrue(self.held('two'))
        self.assertFalse(self.held('one'))

    def test_simultaneous_starts_have_one_owner(self):
        self.ids.add('race')
        def start():
            return subprocess.run([BINARY, 'start', '--id', 'race'], env=self.env,
                                  capture_output=True, text=True, timeout=10).returncode
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as executor:
            self.assertEqual(sorted(executor.map(lambda _: start(), range(2))), [0, 1])
        self.assertTrue(self.held('race'))

    def test_stop_acknowledges_shutdown_before_immediate_restart(self):
        self.ids.add('restart')
        for _ in range(5):
            self.cli('start', '--id', 'restart')
            self.cli('stop', '--id', 'restart')
            self.cli('stop', '--id', 'restart')

    def test_cancellation_cleans_up_descendant_that_ignores_term(self):
        child_file = Path(self.directory.name) / 'stubborn-pid'
        process = self.launch_run('stubborn', '/bin/sh', '-c',
                                 "sh -c 'trap \"\" TERM; echo $$ > \"$1\"; exec sleep 120' sh \"$1\" & wait",
                                 'sh', str(child_file))
        self.wait_for(child_file.exists)
        child_pid = int(child_file.read_text())
        try:
            process.send_signal(signal.SIGTERM)
            process.wait(timeout=8)
            result = subprocess.run(['/bin/ps', '-p', str(child_pid), '-o', 'stat='],
                                    capture_output=True, text=True)
            self.assertTrue(result.returncode != 0 or result.stdout.strip().startswith('Z'),
                            f'Descendant survived cancellation: {child_pid}')
        finally:
            try:
                os.kill(child_pid, signal.SIGKILL)
            except ProcessLookupError:
                pass

    def test_run_can_read_from_a_controlling_terminal(self):
        self.ids.add('tty')
        pid, master = pty.fork()
        if pid == 0:
            os.execve(BINARY, [BINARY, 'run', '--id', 'tty', '--', '/bin/sh', '-c',
                              'read value; printf "read:%s" "$value"'], self.env)
        output = b''
        try:
            os.write(master, b'hello\n')
            deadline = time.monotonic() + 4
            while time.monotonic() < deadline:
                if select.select([master], [], [], 0.1)[0]:
                    try:
                        chunk = os.read(master, 4096)
                    except OSError:
                        break
                    if not chunk:
                        break
                    output += chunk
                    if b'read:hello' in output:
                        break
            self.assertIn(b'read:hello', output)
        finally:
            subprocess.run([BINARY, 'stop', '--id', 'tty'], env=self.env,
                           capture_output=True, timeout=10)
            os.waitpid(pid, 0)
            os.close(master)

    def test_start_preserves_non_socket_endpoint_collision(self):
        self.ids.add('collision')
        endpoint = Path(self.directory.name) / 'collision.sock'
        endpoint.write_text('keep this file')
        self.cli('start', '--id', 'collision', expected=1)
        self.cli('run', '--id', 'collision', '--', '/usr/bin/true', expected=1)
        self.assertTrue(endpoint.exists(), 'An ordinary file was deleted')
        self.assertEqual(endpoint.read_text(), 'keep this file')
        endpoint.unlink()

    def test_terminal_ctrl_c_cleans_up_signal_ignoring_descendant(self):
        self.ids.add('ctrlc')
        child_file = Path(self.directory.name) / 'ctrlc-pid'
        pid, master = pty.fork()
        if pid == 0:
            os.execve(BINARY, [BINARY, 'run', '--id', 'ctrlc', '--', '/bin/sh', '-c',
                              "sh -c 'trap \"\" INT; echo $$ > \"$1\"; exec sleep 120' sh \"$1\" & wait",
                              'sh', str(child_file)], self.env)
        child_pid = None
        try:
            self.wait_for(child_file.exists)
            child_pid = int(child_file.read_text())
            os.write(master, b'\x03')
            deadline = time.monotonic() + 5
            exited = False
            wrapper_status = None
            while time.monotonic() < deadline:
                if select.select([master], [], [], 0.02)[0]:
                    try:
                        os.read(master, 4096)
                    except OSError:
                        pass
                waited, status = os.waitpid(pid, os.WNOHANG)
                if waited == pid:
                    wrapper_status = os.waitstatus_to_exitcode(status)
                    exited = True
                    break
            self.assertTrue(exited, 'Wrapper did not exit after Ctrl-C')
            self.assertIsNotNone(wrapper_status)
            self.wait_for(lambda: self.process_exited(child_pid))
        finally:
            for target in [pid, child_pid]:
                if target is not None:
                    try:
                        os.kill(target, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
            os.close(master)
            try:
                os.waitpid(pid, 0)
            except ChildProcessError:
                pass

    def test_terminal_ctrl_z_suspends_wrapper_and_resumes_command(self):
        self.ids.add('ctrlz')
        pid, master = pty.fork()
        if pid == 0:
            os.execve(BINARY, [BINARY, 'run', '--id', 'ctrlz', '--', '/bin/sh', '-c',
                              'read value; printf "read:%s" "$value"'], self.env)
        output = b''
        try:
            self.wait_for(lambda: 'ctrlz: active' in self.cli('status'))
            os.write(master, b'\x1a')
            def stopped():
                waited, status = os.waitpid(pid, os.WNOHANG | os.WUNTRACED)
                return waited == pid and os.WIFSTOPPED(status)
            self.wait_for(stopped)
            os.kill(pid, signal.SIGCONT)
            os.write(master, b'hello\n')
            deadline = time.monotonic() + 4
            while time.monotonic() < deadline:
                if select.select([master], [], [], 0.1)[0]:
                    try:
                        output += os.read(master, 4096)
                    except OSError:
                        break
                    if b'read:hello' in output:
                        break
            self.assertIn(b'read:hello', output)
        finally:
            try:
                os.kill(pid, signal.SIGCONT)
            except ProcessLookupError:
                pass
            subprocess.run([BINARY, 'stop', '--id', 'ctrlz'], env=self.env,
                           capture_output=True, timeout=10)
            os.waitpid(pid, 0)
            os.close(master)

    def test_invalid_arguments_and_missing_executable_do_not_leave_sessions(self):
        self.cli('status', '--json', expected=2)
        self.cli('start', '0', expected=2)
        self.cli('run', '--', '/nonexistent/espresso-test', expected=1)
        self.assertIn('No CLI sessions', self.cli('status'))


if __name__ == '__main__':
    unittest.main()
