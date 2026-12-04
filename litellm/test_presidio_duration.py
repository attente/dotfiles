import unittest

from local_detectors import ReversiblePresidio


class PresidioDurationTest(unittest.TestCase):
    def test_only_complete_duration_hits_are_exempt(self):
        guardrail = ReversiblePresidio.__new__(ReversiblePresidio)
        for span, label, exempt in [
            ('30 seconds', 'DATE_TIME', True),
            ('five minutes', 'DATE_TIME', True),
            ('2.5 hours', 'DATE_TIME', True),
            ('2 days', 'DATE_TIME', True),
            ('30 seconds ago', 'DATE_TIME', False),
            ('next Tuesday', 'DATE_TIME', False),
            ('3 pm', 'DATE_TIME', False),
            ('2025-07-04', 'DATE_TIME', False),
            ('five minutes', 'LOCATION', False),
        ]:
            with self.subTest(span=span, label=label):
                text = f'Value: {span}.'
                counts = {}
                masked = guardrail._finalize_presidio_anonymize_numbered_tokens(
                    text, [{'start': 7, 'end': 7 + len(span), 'entity_type': label}],
                    {}, counts,
                )
                self.assertEqual(masked, text if exempt else f'Value: <{label}_1>.')
                self.assertEqual(counts, {} if exempt else {label: 1})
