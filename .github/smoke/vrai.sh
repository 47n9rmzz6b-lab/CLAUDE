# Essai de bout en bout avec les vrais modèles, sur un Mac qui a assez de mémoire (lancé par run.sh).
defaults write $ID defaultModel -string "qwen3.5:9b"

phase vrai-index "Vrais modèles : dossier déjà choisi, indexation avec bge-m3"
defaults write $ID reelsFolder -string "$NOTES"
launch 15
new_chat
ax click "=Interroger mes réels" AXButton
arm; LAST_CHAT=-1; waitidle 600
fact index_octets "$(stat -f %z "$DATA/reels.index" 2>/dev/null)"
shot vrai-0-index

number=0
ask() {
  number=$((number + 1))
  phase "vrai-$number" "$1"
  [ "${2:-}" = suite ] || new_chat
  send "$1" 900
  last_reply | python3 -c '
import json, sys
r = json.load(sys.stdin)
print("  modèle :", r["modele"], "| erreur :", r["erreur"])
print("  réponse :", r["texte"])
for source in r["sources"]: print("  note :", source)'
  fact "vrai_$number" "$(last_reply)"
  shot "vrai-$number"
}
ask "Quelle farine pour des crêpes sans gluten, et combien de temps de repos ?"
fact vrai_lien "$(ax find "instagram.com/reel/EXcrepes01" | head -1)"
fact vrai_charge "$(loaded)"
ask "Et combien de temps de chaque côté dans la poêle ?" suite
ask "Résume ce que j'ai enregistré sur l'Italie"
AX_WINDOW=main ax dump > "$SMOKE/ax-italie.txt"
ask "Que disent mes réels sur la plomberie ?"
ask "What should I do to sleep better?"
snapshot fin
fact notes_fin "$(unchanged depart fin)"
quit
cp "$DATA/conversations.json" "$SMOKE/conversations.json"
cp /tmp/facts.tsv "$SMOKE/faits.txt"
