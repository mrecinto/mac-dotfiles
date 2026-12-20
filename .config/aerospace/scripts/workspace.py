#!/usr/bin/python3
"""Workspace history using one connection to AeroSpace's public socket API.

Protocol: https://nikitabobko.github.io/AeroSpace/guide#socket-protocol
No daemon or cached focus state: each invocation reads live focus under a lock.
"""
import fcntl
import json
import os
import pwd
import socket
import struct
import sys

NUMBERED = tuple(str(n) for n in range(1, 11))
SPECIAL = ('W', 'A', 'S', 'D', 'I', 'O')


class AeroSpace:
    def __init__(self, path):
        self.socket = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.socket.settimeout(5)
        try:
            self.socket.connect(path)
            self.socket.sendall(struct.pack('<I', 1))
            if self.read_number() != 1:
                raise RuntimeError('Unsupported AeroSpace socket protocol')
        except BaseException:
            self.close()
            raise

    def close(self):
        self.socket.close()

    def read_exact(self, count):
        data = bytearray()
        while len(data) < count:
            chunk = self.socket.recv(count - len(data))
            if not chunk:
                raise ConnectionError('AeroSpace closed the connection')
            data.extend(chunk)
        return data

    def read_number(self):
        return struct.unpack('<I', self.read_exact(4))[0]

    def command(self, *args):
        request = json.dumps(dict(args=args, stdin='', windowId=None, workspace=None)).encode()
        self.socket.sendall(struct.pack('<I', len(request)) + request)
        length = self.read_number()
        if length > 8 * 1024 * 1024:
            raise RuntimeError('AeroSpace reply is too large')
        answer = json.loads(self.read_exact(length))
        if answer['exitCode'] != 0:
            raise RuntimeError(answer.get('stderr') or 'AeroSpace command failed')
        return answer['stdout'].strip()


def order_path(special):
    name = 'aerospace-special-order' if special else 'aerospace-tab-order'
    return os.path.expanduser('~/Library/Caches/' + name)


def tab_order(special=False):
    """Shared with SketchyBar. History always stores native workspace IDs."""
    default = SPECIAL if special else NUMBERED
    try:
        with open(order_path(special)) as saved:
            order = tuple(saved.read().split())
    except (OSError, UnicodeError):
        return default
    return order if sorted(order) == sorted(default) else default


def swap_tab(client, current, direction):
    special = current in SPECIAL
    if special and not specials_expanded():
        return
    order = list(tab_order(special))
    if special:
        shown = order
    else:
        visible = client.command('list-workspaces', '--monitor', 'all', '--visible').splitlines()
        active = occupied_workspaces(client).union(visible)
        shown = [sid for sid in order if sid in active]
    if current not in shown:
        return
    neighbor = shown.index(current) + (1 if direction == 'right' else -1)
    if not 0 <= neighbor < len(shown):
        return
    i, j = order.index(current), order.index(shown[neighbor])
    order[i], order[j] = order[j], order[i]
    path = order_path(special)
    temporary = path + '.' + str(os.getpid())
    try:
        with open(temporary, 'w') as saved:
            saved.write(' '.join(order))
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    import subprocess
    subprocess.run(['/usr/bin/pkill', '-WINCH', '-x', 'sb-menu-bridge'], check=False)


def specials_expanded():
    try:
        with open(os.path.expanduser('~/Library/Caches/aerospace-special-expanded')) as marker:
            pid = int(marker.read())
        if pid <= 0:
            return False
        os.kill(pid, 0)  # Ignore stale markers left by a stopped bridge.
        return True
    except (OSError, ValueError, OverflowError):
        return False


def label(sid, order):
    if sid in SPECIAL:
        return SPECIAL[tab_order(True).index(sid)]
    return str(order.index(sid) + 1) if sid in order else sid


def validate(action, target):
    if action == 'close' and target in NUMBERED + SPECIAL:
        return
    if action == 'drop-new' and target.isdigit():
        return
    if action in ('numbered', 'slot', 'move', 'group') and target in NUMBERED:
        return
    if action in ('special', 'letter', 'move-letter') and target in SPECIAL:
        return
    if action == 'swap' and target in ('left', 'right'):
        return
    if action == 'occupied' and target in ('next', 'prev'):
        return
    if action in ('toggle-special', 'previous-numbered', 'new', 'overview') and not target:
        return
    raise ValueError('Invalid workspace action or destination')


def occupied_workspaces(client, monitor='all'):
    return set(client.command('list-workspaces', '--monitor', monitor, '--empty', 'no').splitlines())


def navigate(client, action, target, state_dir):
    """Called under the process lock; failed switches never commit new history."""
    if action in ('letter', 'move-letter'):
        target = tab_order(True)[SPECIAL.index(target)]
        if action == 'move-letter':
            client.command('move-node-to-workspace', target)
            return
        action = 'special'
    if action == 'move':
        client.command('move-node-to-workspace', tab_order()[int(target) - 1])
        return
    focused = client.command('list-workspaces', '--focused', '--format', '%{workspace}|%{monitor-id}')
    current, separator, monitor = focused.partition('|')
    if not separator or not current or not monitor.isdigit():
        raise RuntimeError('Invalid focused workspace/monitor reply')
    if action == 'swap':
        swap_tab(client, current, target)
        return
    state_path = os.path.join(state_dir, 'monitor-' + monitor)
    try:
        with open(state_path) as saved:
            values = saved.read().splitlines()
    except FileNotFoundError:
        values = []
    values = (values + [''] * 4)[:4]
    numbered, previous, last_special, special_return = values
    numbered = numbered if numbered in NUMBERED else ''
    previous = previous if previous in NUMBERED else ''
    last_special = last_special if last_special in SPECIAL else ''
    special_return = special_return if special_return in NUMBERED else ''

    # Synchronize history if focus changed through Command-Tab or a bar click.
    if current in NUMBERED and numbered != current:
        previous, numbered = numbered or previous, current

    if action == 'slot':
        order = tab_order()
        index = int(target) - 1
        # An empty focused tab must not raise the limit on the next keypress.
        if index > 0 and current not in order[index:]:
            busy = occupied_workspaces(client)
            next_index = max((i + 1 for i, sid in enumerate(order) if sid in busy), default=0)
            index = min(index, next_index)
        target = order[index]
        action = 'numbered'

    if action in ('new', 'drop-new'):
        window = target if action == 'drop-new' else None
        # Never summon another display's visible or occupied workspace.
        busy = occupied_workspaces(client)
        if not window and current in NUMBERED and current not in busy:
            return current
        busy.update(client.command('list-workspaces', '--monitor', 'all', '--visible').splitlines())
        target = next((sid for sid in tab_order() if sid not in busy and sid != current), '')
        if not target:
            return
        if window:
            client.command('move-node-to-workspace', '--window-id', window, target)
        action = 'numbered'

    if action == 'occupied':
        occupied = occupied_workspaces(client, monitor)
        step = 1 if target == 'next' else -1
        order = tab_order() + (tab_order(True) if specials_expanded() else ())
        index = order.index(current) if current in order else (-1 if step == 1 else len(order))
        target = next((order[(index + step * n) % len(order)] for n in range(1, len(order) + 1)
                       if order[(index + step * n) % len(order)] in occupied), '')
        if not target or target == current:
            return
        action = 'special' if target in SPECIAL else 'numbered'

    destination = ''
    if action == 'numbered':
        destination = target
        if target != current:
            if numbered and numbered != target:
                previous = numbered
            numbered = target
    elif action == 'special':
        if current == target:
            destination = special_return
        else:
            destination = target
            if current in NUMBERED:
                special_return = current
            last_special = target
    elif action == 'toggle-special':
        if current in SPECIAL:
            destination = special_return
        elif current in NUMBERED and last_special:
            destination = last_special
            special_return = current
    elif action == 'previous-numbered' and previous:
        destination = previous
        numbered, previous = previous, numbered

    if destination and destination != current:
        client.command('summon-workspace', destination)

    updated = [numbered, previous, last_special, special_return]
    if updated != values:
        temporary = state_path + '.' + str(os.getpid())
        try:
            with open(temporary, 'w') as saved:
                saved.write('\n'.join(updated) + '\n')
            os.replace(temporary, state_path)
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)
    return destination

def close_workspace(client, target):
    """Only close windows still in the confirmed workspace, never late arrivals."""
    import subprocess

    def snapshot():
        rows = client.command('list-windows', '--workspace', target, '--format',
                              '%{window-id}|%{app-pid}|%{app-name}')
        return {tuple(row.split('|', 2)) for row in rows.splitlines() if row.count('|') >= 2}

    original = snapshot()
    if not original:
        return
    apps = ', '.join(sorted({name for _, _, name in original}))
    prompt = f'Close all {len(original)} windows on workspace {label(target, tab_order())}?\n\n{apps}'
    result = subprocess.run(['osascript', '-e', '''on run argv
        display dialog (item 1 of argv) buttons {"Cancel", "Close windows"} default button "Cancel" cancel button "Cancel" with icon caution
    end run''', prompt], capture_output=True)
    if result.returncode:
        return
    for window, _, _ in sorted(original & snapshot()):
        if window.isdigit():
            client.command('close', '--window-id', window)


def overview(client):
    """Use a native picker for hidden AeroSpace windows that Mission Control misses."""
    import subprocess
    windows = json.loads(client.command('list-windows', '--all', '--json', '--format',
                         '%{workspace}%{window-id}%{app-name}%{window-title}'))
    labels = {}
    order = tab_order()
    for row in windows:
        title = ' '.join((row.get('window-title') or '').split())[:90]
        entry = f"{label(row['workspace'], order)}   {row['app-name']} — {title}   · {row['window-id']}"
        labels[entry] = str(row['window-id'])
    if not labels:
        return
    choice = subprocess.run(['osascript', '-e', '''on run argv
        set picked to choose from list argv with prompt "Focus a window" with title "AeroSpace"
        if picked is not false then return item 1 of picked
    end run''', *sorted(labels)], capture_output=True, text=True)
    selected = labels.get(choice.stdout.rstrip())
    if selected:
        client.command('focus', '--window-id', selected)


def main():
    if len(sys.argv) not in (2, 3):
        raise ValueError('Expected workspace action and optional destination')
    action, target = sys.argv[1], sys.argv[2] if len(sys.argv) == 3 else ''
    search = action == 'new-search'
    if search:
        action = 'new'
    validate(action, target)
    if action == 'group':
        script = os.path.join(os.path.dirname(__file__), 'move-workspace-windows.sh')
        os.execl('/bin/bash', 'bash', script, tab_order()[int(target) - 1])
    user = pwd.getpwuid(os.getuid()).pw_name
    path = '/tmp/bobko.aerospace-' + user + '.sock'
    # Never hold the history lock across an interactive dialog.
    if action in ('close', 'overview'):
        client = AeroSpace(path)
        try:
            if action == 'close':
                close_workspace(client, target)
            else:
                overview(client)
        finally:
            client.close()
        return
    state_dir = '/tmp/aerospace-workspace-state-' + user
    os.makedirs(state_dir, mode=0o700, exist_ok=True)
    # Kernel lock releases on exit/crash. Serialize before reading live focus,
    # so rapid keypresses cannot make decisions using pre-lock stale state.
    descriptor = os.open(os.path.join(state_dir, '.history.lock'), os.O_CREAT | os.O_RDWR, 0o600)
    with os.fdopen(descriptor, 'r+') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        client = AeroSpace(path)
        try:
            destination = navigate(client, action, target, state_dir)
        finally:
            client.close()

    if search and destination:
        os.execl('/usr/bin/osascript', 'osascript', '-e',
                 'tell application "System Events" to key code 49 using command down')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, RuntimeError, KeyError) as error:
        print('workspace: ' + str(error), file=sys.stderr)
        sys.exit(1)
