import ast
import html
import re
import unittest
from pathlib import Path


# Exercise the notification formatter without loading the Nix service's dependencies.
source = Path(__file__).with_name('local_detectors.py')
namespace = {'re': re, 'html': html}
tree = ast.parse(source.read_text())
tree.body = [node for node in tree.body if getattr(node, 'name', '') == 'redacted_sentences']
exec(compile(tree, str(source), 'exec'), namespace)


class RedactionNoticeTest(unittest.TestCase):
    def test_only_sentences_with_masks_are_shown(self):
        format_sentences = namespace.get('redacted_sentences', lambda *_: [])
        self.assertEqual(format_sentences([
            'No change. Send it to <EMAIL_ADDRESS_1>. Another sentence!',
            'Use <SECRET_1> and <CREDENTIAL>.\nLeave this out.',
            '<b>Keep <API_TOKEN> masked.</b>',
        ], {'<EMAIL_ADDRESS_1>', '<CREDENTIAL>', '<API_TOKEN>'}, True), [
            'Send it to &lt;EMAIL_ADDRESS_1&gt;.',
            'Use &lt;SECRET_1&gt; and &lt;CREDENTIAL&gt;.',
            '&lt;b&gt;Keep &lt;API_TOKEN&gt; masked.&lt;/b&gt;',
        ])
