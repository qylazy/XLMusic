"""Run from apps/xl_music with pypinyin==0.56.0 opencc-python-reimplemented==0.1.7."""
import gzip
from pathlib import Path
import sys
from urllib.request import urlopen
from opencc import OpenCC
from pypinyin.constants import PINYIN_DICT, PHRASES_DICT

REV = '259f0e48bba840c3a2e0d117539e96937f3d89bc'
simplify = OpenCC('t2s')


def rows(kind):
    url = f'https://raw.githubusercontent.com/rime/rime-cantonese/{REV}/jyut6ping3.{kind}.dict.yaml'
    data = ((Path(sys.argv[1]) / url.split('/')[-1]).read_bytes()
            if len(sys.argv) > 1 else urlopen(url, timeout=60).read())
    for line in data.decode().splitlines():
        fields = line.split('\t')
        if len(fields) >= 2 and all('一' <= c <= '鿿' for c in fields[0]):
            yield fields[0], fields[1], int(fields[2].rstrip('%')) if len(fields) > 2 else 100


def save(name, singles, words):
    readings = dict(singles)
    for word, sound in words:
        if 2 <= len(word) <= 4 and len(word) == len(sound.split()) and all(c in singles for c in word):
            if sound != ' '.join(singles[c] for c in word):
                readings.setdefault(word, sound)
    text = ''.join(f'{k}\t{v}\n' for k, v in sorted(readings.items()))
    Path(f'assets/{name}.tsv.gz').write_bytes(gzip.compress(text.encode(), mtime=0))


jyut = {}
for char, sound, weight in sorted(rows('chars'), key=lambda r: -r[2]):
    jyut.setdefault(char, sound)
# Prefer literary readings for common ties when singing written Chinese.
jyut.update({'到': 'dou3', '上': 'soeng6', '會': 'wui5', '聽': 'ting1'})
for char, sound in list(jyut.items()):
    jyut.setdefault(simplify.convert(char), sound)


def phrases():
    for word, sound, _ in rows('words'):
        yield word, sound
        yield simplify.convert(word), sound


save('jyutping', jyut, phrases())
save('pinyin', {chr(k): v.split(',')[0] for k, v in PINYIN_DICT.items() if 0x4e00 <= k <= 0x9fff},
     ((k, ' '.join(s[0] for s in v)) for k, v in PHRASES_DICT.items()))
