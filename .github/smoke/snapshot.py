"""Contenu, taille, droits et dates de tout un dossier : python3 snapshot.py <dossier> <fichier json>"""
import hashlib
import json
import os
import sys

root, result = sys.argv[1], {}
for folder, folders, files in os.walk(root):
    for path in [folder] + [os.path.join(folder, name) for name in files]:
        info = os.stat(path)
        content = "dossier" if os.path.isdir(path) else hashlib.sha256(open(path, "rb").read()).hexdigest()
        result[os.path.relpath(path, root)] = [content, info.st_size, info.st_mode, info.st_mtime_ns]
json.dump(result, open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False, indent=1, sort_keys=True)
print(len(result), "éléments relevés")
