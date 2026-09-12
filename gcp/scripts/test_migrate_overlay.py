import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location('migration', Path(__file__).with_name('migrate-overlay.py'))
migration = importlib.util.module_from_spec(spec)
spec.loader.exec_module(migration)


class SchemaDigestTest(unittest.TestCase):
    def test_only_audited_equivalent_array_casts_are_normalized(self):
        values = ('en', 'zh-CN', 'es', 'ja', 'de', 'ru', 'ko', 'fr')
        prefix = '    CONSTRAINT user_preferences_preferred_locale_check CHECK (((preferred_locale)::text = ANY '
        original = prefix + '((ARRAY[' + ', '.join("'" + v + "'::character varying" for v in values) + '])::text[]))),'
        restored = prefix + '(ARRAY[' + ', '.join("('" + v + "'::character varying)::text" for v in values) + ']))),'
        self.assertEqual(migration.schema_digest(original), migration.schema_digest(restored))
        self.assertNotEqual(migration.schema_digest(original), migration.schema_digest(restored.replace("'en'", "'xx'")))
        self.assertNotEqual(migration.schema_digest(original), migration.schema_digest(restored.replace(' = ANY ', ' <> ANY ')))

    def test_security_nonces_and_comments_are_not_schema(self):
        self.assertEqual(migration.schema_digest('\\restrict abc\n-- metadata\nCREATE TABLE a();\n\\unrestrict abc'),
                         migration.schema_digest('CREATE TABLE a();'))

    def test_psql_stdin_is_forwarded(self):
        self.assertIn('-i', migration.docker('overlay-postgres', 'psql', interactive=True))


if __name__ == '__main__':
    unittest.main()
