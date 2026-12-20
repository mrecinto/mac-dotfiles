"""Exercise workspace actions without connecting to a real bar or closing apps."""
import importlib.util
from pathlib import Path
import subprocess
import unittest
from unittest.mock import Mock, patch


ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('workspace', ROOT / '.config/aerospace/scripts/workspace.py')
workspace = importlib.util.module_from_spec(spec)
spec.loader.exec_module(workspace)


class WorkspaceActions(unittest.TestCase):
    @patch('subprocess.run')
    def test_close_cancel(self, dialog):
        client = Mock()
        client.command.return_value = '101|9|App'
        dialog.return_value.returncode = 1
        workspace.close_workspace(client, 'W')
        self.assertEqual(client.command.call_count, 1)

    @patch('subprocess.run')
    def test_close_rechecks_membership_and_process(self, dialog):
        client = Mock()
        client.command.side_effect = [
            '101|9|App\n102|8|Editor\n103|4|Terminal',
            '101|9|App\n102|7|Other\n104|4|Terminal', ''
        ]
        dialog.return_value.returncode = 0
        workspace.close_workspace(client, '2')
        client.command.assert_called_with('close', '--window-id', '101')
        self.assertEqual(client.command.call_count, 3)

    def test_drop_new(self):
        import tempfile
        client = Mock()
        client.command.side_effect = ['1|1', '1\n3', '1\n2', '', '']
        with tempfile.TemporaryDirectory() as directory, patch.dict(workspace.os.environ, HOME=directory):
            workspace.navigate(client, 'drop-new', '90', directory)
        self.assertEqual(client.command.call_args_list[-2].args,
                         ('move-node-to-workspace', '--window-id', '90', '4'))
        client.command.assert_called_with('summon-workspace', '4')

    def test_refresh_does_not_navigate(self):
        subprocess.run(['/bin/sh', ROOT / '.config/sketchybar/plugins/space.sh'],
                       env={'SENDER': 'forced'}, check=True)
