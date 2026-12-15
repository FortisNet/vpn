"""Select only the lab Connect action and emulator VPN system dialog."""
import re
import sys
from xml.etree import ElementTree

action = 'Disconnect' if sys.argv[2:] == ['disconnect'] else 'Connect'
nodes = list(ElementTree.parse(sys.argv[1]).iter('node'))
for node in nodes:
    label = node.get('content-desc') or node.get('text')
    package = node.get('package')
    if package == 'io.fortisnet.vpn' and label == 'Disconnect' and action == 'Connect':
        print('wait')
        break
    if ((package == 'io.fortisnet.vpn' and label == action) or
            (action == 'Connect' and package == 'com.android.vpndialogs' and node.get('resource-id') == 'android:id/button1')):
        if node.get('enabled') == 'true':
            x, y, right, bottom = map(int, re.findall(r'\d+', node.get('bounds')))
            print((x + right) // 2, (y + bottom) // 2)
            break
