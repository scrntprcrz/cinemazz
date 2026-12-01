#!/usr/bin/env python3
"""Fetch the pinned public model, verify hashes, prepare Swift BPE tables and compile Core ML."""
import concurrent.futures, hashlib, json, pathlib, struct, subprocess, urllib.request
root = pathlib.Path(__file__).resolve().parents[1]
cache = root / '.laya-download'
output = root / 'Sources/Resources/Laya'
revision = '7503714810747a879b1e310074a9398bc573e739'
base = f'https://huggingface.co/aac6fef/laya-multilingual-coreml-ane-w8/resolve/{revision}/'
cache.mkdir(exist_ok=True)
output.mkdir(parents=True, exist_ok=True)
def download(name, spec=None):
    path = cache / name
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists() or (spec and path.stat().st_size != spec['bytes']):
        urllib.request.urlretrieve(base + name, path)
    if spec and hashlib.sha256(path.read_bytes()).hexdigest() != spec['sha256']:
        raise RuntimeError(f'Hash mismatch: {name}')
    return path
manifest = json.loads(download('coreml_config.json').read_text())
with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
    list(pool.map(lambda pair: download(*pair), manifest['files'].items()))
import shutil
for name in ['LICENSE', 'NOTICE']:
    shutil.copy2(download(name), output/name)
shutil.copy2(cache/'host_weights.safetensors', output/'host_weights.safetensors')
shutil.copy2(cache/'coreml_config.json', output/'coreml_config.json')
full_tokenizer = json.loads((cache/'tokenizer/tokenizer.json').read_text())
(output/'added-tokens.json').write_text(json.dumps(full_tokenizer['added_tokens'], ensure_ascii=False))
tokenizer = full_tokenizer['model']
vocab = tokenizer['vocab']
(output/'vocab.json').write_text(json.dumps(vocab, ensure_ascii=False))
with (output/'merges.bin').open('wb') as stream:
    for left, right in tokenizer['merges']:
        stream.write(struct.pack('<III', vocab[left], vocab[right], vocab[left+right]))
subprocess.run(['xcrun', 'coremlcompiler', 'compile', str(cache/'model.mlpackage'), str(output)], check=True)
(output/'provenance.json').write_text(json.dumps({'repository':manifest['repository'], 'revision':revision,'tokenizer':'Metaspace BPE, native Swift','question_type':'noul','quantization':'W8'}, indent=2))
print(output)
