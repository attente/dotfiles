import ast
import hashlib
import os
import re
import unittest
import unicodedata
from pathlib import Path


source = Path(__file__).with_name('local_detectors.py')
namespace = {'hashlib': hashlib, 're': re, 'unicodedata': unicodedata}
tree = ast.parse(source.read_text())
tree.body = [node for node in tree.body if getattr(node, 'name', '') == 'contains_bip39']
exec(compile(tree, str(source), 'exec'), namespace)


class Bip39Test(unittest.TestCase):
    def test_checksum_and_embedded_phrase(self):
        path = os.environ.get('BIP39_WORDLIST')
        if not path:
            self.skipTest('set BIP39_WORDLIST to the bundled English wordlist')
        words = {word: i for i, word in enumerate(Path(path).read_text().splitlines())}
        detect = namespace.get('contains_bip39', lambda *_: False)
        # Public all-zero entropy vector. Never use it for a real wallet.
        prefix = 'abandon ' * 11
        self.assertTrue(detect('Example: [' + prefix.upper() + '\u3000about].', words))
        self.assertFalse(detect(prefix + 'abandon', words))
