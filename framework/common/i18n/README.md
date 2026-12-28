# i18n: the launcher and the quick menu (F1) in more languages (2026-12-20, FFX: English, Portuguese, French, Spanish, German; Italian from 2026-12-21; Japanese from 2026-12-27)

- English and Portuguese stay in the code: `T(L"en", L"pt")` (launcher) and `keymap::tr("en", "pt")` (engine, UTF-8).
- French, Spanish, German, Italian and Japanese come from tables by the English text (each entry: English: (French, Spanish, German, Italian, Japanese)):
  - `engine_tr.py` → `gen.py engine_tr.py <engine>/host/lang.inc narrow` (keymap.cpp includes it);
  - `launcher_tr.py` → `gen.py launcher_tr.py <launcher dir>/launcher_lang.inc wide` (launcher.cpp includes it; both launcher copies);
  - the game's own texts (e.g. its Game options) in a TSV that the game reads through `PS2_LANG_FILE` (English, French, Spanish,
    German, Italian, Japanese separated by tabs; FFX: `assets/cheats/options_lang.tsv`).
- `extract.py` lists the English/Portuguese pairs of the sources (T, say, tr, trf, the name arrays) to see what is missing.
- `from_inc.py <x.inc> <table.py>`: the way back, when a text was changed in a game's `.inc`: bring it here, so that the next game gets it.
- `letras_ja.py`: makes the Japanese letters of the launcher and F1 (a part of M PLUS 1p, OFL, with only the letters the texts use). Run it again when a Japanese text changes.
- A text not in a table stays in English. Format specifiers (%d, %ls, %s, %.0f) keep their order in every language.
- New game: add its texts to the tables (or its TSV), run gen.py, build; the language list in the launcher and the flags in F1 come
  with the engine and the common launcher.
- Another language: a column in both tables and in the game's TSV, gen.py's column list, the codes and names in `keymap.cpp` and
  `launcher.cpp` (kLanguageCount / kLangCount), a flag in `quickmenu.cpp flag_colour` and `launcher.cpp draw_flag`, and a choice in the
  game's `recomplauncher.json`.
