"""History semantics and AeroSpace IPC, without touching the real desktop."""
import importlib.util
import json
from pathlib import Path
import socket
import struct
import tempfile
import threading
import unittest
from unittest.mock import patch, Mock

SOURCE = Path(__file__).resolve().parents[1] / '.config/aerospace/scripts/workspace.py'
spec = importlib.util.spec_from_file_location('workspace', SOURCE)
workspace = importlib.util.module_from_spec(spec)
spec.loader.exec_module(workspace)


class FakeAeroSpace:
    def __init__(self, current='2', monitor='1'):
        self.current, self.monitor = current, monitor
        self.occupied = ['2', '5', '10', 'W']
        self.moves = []
        self.fail = False

    def command(self, *args):
        if args[:2] == ('list-workspaces', '--focused'):
            return self.current + '|' + self.monitor
        if args == ('list-workspaces', '--monitor', 'all', '--empty', 'no'):
            return '\n'.join(self.occupied)
        if args == ('list-workspaces', '--monitor', 'all', '--visible'):
            return self.current + '\n1'
        if args[:2] == ('list-workspaces', '--monitor'):
            assert args[2] == self.monitor
            return '\n'.join(self.occupied)
        if args[0] == 'summon-workspace':
            if self.fail:
                raise RuntimeError('simulated switch failure')
            self.current = args[1]
            self.moves.append(args[1])
            return ''
        raise AssertionError(args)


class HistoryTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.directory = Path(self.temporary.name)
        self.client = FakeAeroSpace()
        home = patch.dict(workspace.os.environ, HOME=str(self.directory))
        home.start()
        self.addCleanup(home.stop)

    def test_jump_past_last_opens_next_and_records_actual_destination(self):
        self.client.occupied = ['1', '2', '3', 'W']
        self.navigate('slot', '5')
        self.assertEqual(self.client.moves, ['4'])
        self.assertEqual(self.history()[:2], ['4', '2'])
        self.navigate('previous-numbered')
        self.assertEqual(self.client.current, '2')

    def test_empty_slot_does_not_raise_the_limit(self):
        self.client.occupied = ['1', '2', '3', 'W']
        for key in ('5', '5', '8', '10'):
            self.navigate('slot', key)
        self.navigate('new')
        self.assertEqual(self.client.moves, ['4'])
        self.assertEqual(self.history()[:2], ['4', '2'])
        self.client.occupied.append('4')
        self.navigate('slot', '10')
        self.assertEqual(self.client.moves, ['4', '5'])

    def test_existing_slot_after_gap_is_still_direct(self):
        self.client.occupied = ['1', '2', '5']
        self.navigate('slot', '5')
        self.assertEqual(self.client.current, '5')

    def test_jump_from_special_uses_displayed_order(self):
        self.client.current = 'W'
        self.client.occupied = ['1', '2', '9', 'W']
        order = ('9', '2', '1', '7', '5', '6', '4', '8', '3', '10')
        with patch.object(workspace, 'tab_order', return_value=order):
            self.navigate('slot', '10')
            self.assertEqual(self.client.current, '7')
            self.assertEqual(workspace.label(self.client.current, order), '4')

    def test_reordered_slot_routes_focus_move_and_return(self):
        order = self.directory / 'Library/Caches/aerospace-tab-order'
        order.parent.mkdir(parents=True)
        order.write_text('2 3 1 4 5 6 7 8 9 10')
        self.navigate('slot', '3')
        self.assertEqual(self.client.current, '1')
        self.assertEqual(workspace.label('1', workspace.tab_order()), '3')
        client = Mock()
        workspace.navigate(client, 'move', '3', self.directory)
        client.command.assert_called_once_with('move-node-to-workspace', '1')
        self.navigate('previous-numbered')
        self.assertEqual(self.client.current, '2')
        order.write_text('2 2 1 4 5 6 7 8 9 10')
        self.assertEqual(workspace.tab_order(), workspace.NUMBERED)

    @patch('subprocess.run')
    def test_swap_visible_numbers_preserves_focus_and_edges(self, signal):
        (self.directory / 'Library/Caches').mkdir(parents=True)
        self.client.current = '1'
        self.navigate('swap', 'left')
        signal.assert_not_called()
        self.client.current = '2'
        self.navigate('swap', 'right')
        self.assertEqual(self.client.moves, [])
        self.assertEqual([i for i in workspace.tab_order() if i in self.client.occupied], ['5', '2', '10'])
        self.navigate('swap', 'left')
        self.assertEqual(workspace.tab_order(), workspace.NUMBERED)
        self.assertEqual(signal.call_count, 2)

    @patch('subprocess.run')
    def test_special_swap_preserves_labels_and_routes_shortcuts(self, signal):
        marker = self.directory / 'Library/Caches/aerospace-special-expanded'
        marker.parent.mkdir(parents=True)
        self.client.current = 'W'
        self.navigate('swap', 'right')
        signal.assert_not_called()
        marker.write_text(str(workspace.os.getpid()))
        self.navigate('swap', 'left')
        signal.assert_not_called()
        self.navigate('swap', 'right')
        self.assertEqual(self.client.moves, [])
        self.assertEqual(workspace.label('W', workspace.tab_order()), 'A')
        self.assertEqual(workspace.tab_order(True), tuple('AWSDIO'))
        self.client.occupied.append('A')
        self.navigate('occupied', 'prev')
        self.assertEqual(self.client.current, 'A')
        self.navigate('letter', 'A')
        self.assertEqual(self.client.current, 'W')
        client = Mock()
        workspace.navigate(client, 'move-letter', 'W', self.directory)
        client.command.assert_called_once_with('move-node-to-workspace', 'A')
        self.navigate('swap', 'left')
        self.assertEqual(workspace.tab_order(True), workspace.SPECIAL)

    def test_reordered_cycle_and_new(self):
        with patch.object(workspace, 'tab_order', return_value=('2','10','5','4','1','3','6','7','8','9')):
            self.navigate('occupied', 'next')
            self.assertEqual(self.client.current, '10')
            self.navigate('new')
            self.assertEqual(self.client.current, '4')

    def navigate(self, action, target=''):
        workspace.validate(action, target)
        workspace.navigate(self.client, action, target, str(self.directory))

    def history(self, monitor='1'):
        return (self.directory / ('monitor-' + monitor)).read_text().splitlines()

    def test_numbered_previous_and_external_switch(self):
        self.navigate('numbered', '5')
        self.assertEqual(self.history()[:2], ['5', '2'])
        self.navigate('previous-numbered')
        self.assertEqual(self.client.current, '2')
        self.assertEqual(self.history()[:2], ['2', '5'])
        self.client.current = '10'  # Command-Tab or bar click bypassed our script.
        self.navigate('previous-numbered')
        self.assertEqual(self.client.current, '2')
        self.assertEqual(self.history()[:2], ['2', '10'])

    def test_special_origin_survives_switching_letters(self):
        self.navigate('special', 'W')
        self.navigate('special', 'A')
        self.navigate('special', 'A')  # Same letter returns to origin.
        self.assertEqual(self.client.current, '2')
        self.assertEqual(self.history()[2:], ['A', '2'])
        self.navigate('toggle-special')
        self.assertEqual(self.client.current, 'A')
        self.navigate('toggle-special')
        self.assertEqual(self.client.current, '2')

    def test_new_origin_updates_special_return(self):
        self.navigate('special', 'W')
        self.navigate('numbered', '5')
        self.navigate('toggle-special')
        self.navigate('toggle-special')
        self.assertEqual(self.client.current, '5')
        self.assertEqual(self.history()[2:], ['W', '5'])

    def test_monitor_history_is_independent(self):
        self.navigate('numbered', '5')
        first = self.history()
        self.client.monitor, self.client.current = '2', '3'
        self.navigate('special', 'S')
        self.assertEqual(self.history(), first)
        self.assertEqual(self.history('2'), ['3', '', 'S', '3'])

    def test_occupied_skips_and_wraps_both_directions(self):
        for current, direction, expected in [('2', 'next', '5'), ('10', 'next', '2'),
                                              ('2', 'prev', '10'), ('4', 'prev', '2'),
                                              ('W', 'next', '2'), ('W', 'prev', '10')]:
            with self.subTest(current=current, direction=direction):
                self.client.current = current
                self.navigate('occupied', direction)
                self.assertEqual(self.client.current, expected)

    def test_cycle_expanded_specials_and_collapse(self):
        marker = self.directory / 'Library/Caches/aerospace-special-expanded'
        marker.parent.mkdir(parents=True)
        marker.write_text(str(workspace.os.getpid()))
        self.client.occupied = ['O', 'D', 'W', '2', '10']
        self.client.current = '10'
        for expected in ['W', 'D', 'O', '2']:
            self.navigate('occupied', 'next')
            self.assertEqual(self.client.current, expected)
        for expected in ['O', 'D', 'W', '10']:
            self.navigate('occupied', 'prev')
            self.assertEqual(self.client.current, expected)
        self.navigate('occupied', 'next')
        self.client.occupied = ['W']
        self.navigate('occupied', 'next')
        self.assertEqual(self.client.current, 'W')
        marker.unlink()
        self.client.occupied = ['W', 'D', '2', '10']
        self.navigate('occupied', 'next')
        self.assertEqual(self.client.current, '2')
        self.navigate('occupied', 'prev')
        self.assertEqual(self.client.current, '10')

    def test_empty_or_only_current_does_not_switch(self):
        for occupied in ([], ['2']):
            self.client.occupied = occupied
            self.navigate('occupied', 'next')
        self.assertEqual(self.client.moves, [])

    def test_failed_switch_does_not_modify_saved_history(self):
        self.navigate('numbered', '5')
        before = self.history()
        self.client.fail = True
        with self.assertRaises(RuntimeError):
            self.navigate('special', 'W')
        self.assertEqual(self.history(), before)
        self.assertFalse(list(self.directory.glob('monitor-*.*')))

    def test_invalid_saved_state_is_sanitized(self):
        (self.directory / 'monitor-1').write_text('bogus\n100\nZ\n999\n')
        self.navigate('numbered', '2')
        self.assertEqual(self.history(), ['2', '', '', ''])
        self.assertEqual(self.client.moves, [])

    def test_new_skips_visible_and_occupied_and_records_history(self):
        self.navigate('new')
        self.navigate('previous-numbered')
        self.assertEqual(self.client.moves, ['3', '2'])

    def test_new_at_capacity_does_nothing(self):
        self.client.occupied = workspace.NUMBERED
        self.navigate('new')
        self.assertEqual(self.client.moves, [])

    def test_missing_history_toggle_is_noop(self):
        self.navigate('toggle-special')
        self.navigate('previous-numbered')
        self.assertEqual(self.client.moves, [])

    def test_invalid_targets_are_rejected(self):
        for action, target in [('numbered', '0'), ('special', 'X'), ('occupied', 'bad'),
                               ('unknown', ''), ('toggle-special', 'W')]:
            with self.assertRaises(ValueError):
                workspace.validate(action, target)


class ProtocolTests(unittest.TestCase):
    def test_fragmented_frames_connection_reuse_and_command_failure(self):
        with tempfile.TemporaryDirectory() as directory:
            path = str(Path(directory) / 'server.sock')
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as listener:
                listener.bind(path)
                listener.listen(1)
                errors, requests = [], []

                def serve():
                    try:
                        connection, _ = listener.accept()
                        with connection:
                            connection.settimeout(2)

                            def exact(n):
                                data = b''
                                while len(data) < n:
                                    chunk = connection.recv(n - len(data))
                                    if not chunk:
                                        raise EOFError()
                                    data += chunk
                                return data

                            self.assertEqual(struct.unpack('<I', exact(4))[0], 1)
                            connection.sendall(struct.pack('<I', 1))
                            for exit_code, stdout in [(0, '2|1\n'), (0, ''), (1, '')]:
                                size = struct.unpack('<I', exact(4))[0]
                                requests.append(json.loads(exact(size)))
                                response = json.dumps(dict(exitCode=exit_code, stdout=stdout,
                                                           stderr='failed' if exit_code else '')).encode()
                                frame = struct.pack('<I', len(response)) + response
                                for byte in frame:
                                    connection.sendall(bytes([byte]))
                    except BaseException as error:
                        errors.append(error)

                server = threading.Thread(target=serve, daemon=True)
                server.start()
                client = workspace.AeroSpace(path)
                try:
                    self.assertEqual(client.command('list-workspaces', '--focused'), '2|1')
                    self.assertEqual(client.command('summon-workspace', '5'), '')
                    with self.assertRaisesRegex(RuntimeError, 'failed'):
                        client.command('summon-workspace', 'W')
                finally:
                    client.close()
                    server.join(timeout=3)
                self.assertFalse(server.is_alive())
                self.assertEqual(errors, [])
                self.assertEqual(len(requests), 3)
                self.assertEqual(requests[1]['args'], ['summon-workspace', '5'])


if __name__ == '__main__':
    unittest.main()
