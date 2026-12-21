import re, sys, json
R = sys.argv[1]  # lekha root
STR = r'"((?:[^"\\]|\\.)*)"'
def unesc(s):
    s = re.sub(r'\\u\{([0-9a-fA-F]+)\}', lambda m: chr(int(m.group(1), 16)), s)
    return s.replace('\\"', '"').replace('\\\\', '\\').replace('\\t', '\t').replace('\\n', '\n')
def check_tsv(rows):
    for a, b in rows:
        assert '\t' not in a + b and '\n' not in a + b, (a, b)
# okkhor
src = open(f'{R}/ref/okkhor/tests/tests.rs', encoding='utf-8').read()
pairs = [(unesc(i), unesc(e)) for e, i in re.findall(r'assert_eq!\(\s*' + STR + r'\s*,\s*p\.convert\(\s*' + STR + r'\s*\)\s*,?\s*\)', src)]
check_tsv(pairs)
open(f'{R}/src/engine/phonetic/testdata/avro_golden.tsv', 'w', encoding='utf-8').write(''.join(f'{i}\t{e}\n' for i, e in pairs))
print('avro', len(pairs), 'of', src.count('assert_eq!'))
# upodesh
src = open(f'{R}/ref/upodesh/src/avro/suggest.rs', encoding='utf-8').read()
fx = [(unesc(i), unesc(e)) for i, e in re.findall(r'assert_eq!\(\s*fix_string\(\s*' + STR + r'\s*\)\s*,\s*' + STR + r'\s*\)', src)]
sg = []
for i, body in re.findall(r'assert_eq!\(\s*sort\(\s*suggest\.suggest\(\s*' + STR + r'\s*\)\s*\)\s*,\s*vec!\[(.*?)\]\s*\)', src, re.S):
    sg.append((unesc(i), '|'.join(sorted(unesc(w) for w in re.findall(STR, body)))))
check_tsv(fx); check_tsv(sg)
open(f'{R}/src/engine/search/testdata/fix_string_golden.tsv', 'w', encoding='utf-8').write(''.join(f'{i}\t{e}\n' for i, e in fx))
open(f'{R}/src/engine/search/testdata/suggest_golden.tsv', 'w', encoding='utf-8').write(''.join(f'{i}\t{e}\n' for i, e in sg))
print('fix', len(fx), 'suggest', len(sg), 'of', src.count('assert_eq!'))
