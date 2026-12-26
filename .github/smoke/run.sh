#!/bin/bash
# Vérification de « Mes réels » sur un Mac de la CI, avec un vrai Ollama (temporaire).
set -u
ROOT="$GITHUB_WORKSPACE"
TOOLS="$ROOT/.github/smoke"
APP="$ROOT/OllamaChat/build/Ollama Chat.app"
SMOKE=/tmp/smoke-out
DATA="$HOME/Library/Application Support/OllamaChat"
NOTES="$HOME/Downloads/Mes réels"
ID=com.ollamachat.desktop
mkdir -p "$SMOKE"
: > /tmp/phases.txt
: > /tmp/facts.tsv
: > /tmp/connexions.txt
: > /tmp/searx.log

# Ce que le rapport vérifiera.
fact() { printf '%s\t%s\n' "$1" "$2" >> /tmp/facts.tsv; echo "  $1 = $2"; }
loaded() { curl -s http://localhost:11434/api/ps | python3 -c '
import json, sys
print(" ".join("%s:%.2fGo:ctx%s" % (m["name"], m["size"] / 1e9, m.get("context_length")) for m in json.load(sys.stdin)["models"]) or "aucun")'; }
present() { ax find "$@" >/dev/null && echo oui || echo non; }
shot() {
  screencapture -x "/tmp/$1.png" && sips -Z 1400 -s format jpeg -s formatOptions 74 "/tmp/$1.png" --out "$SMOKE/$1.jpg" >/dev/null && echo "  [capture] $1"
}
key() { osascript -e "tell application \"System Events\" to $1" >/dev/null; sleep 0.5; }
paste() { printf '%s' "$1" | LANG=en_US.UTF-8 pbcopy; key 'keystroke "v" using command down'; }
enter() { key 'key code 36'; }
esc() { key 'key code 53'; }
activate() { osascript -e 'tell application "Ollama Chat" to activate' >/dev/null; sleep 1; }
ax() { /tmp/ax "$@"; }
state() { python3 -c "import json,sys;print(json.load(open('/tmp/proxy_state.json'))[sys.argv[1]])" "$1" 2>/dev/null || echo 0; }
allow_prompts() { /tmp/ax allow; }
phase() { echo; echo "=== $* ==="; echo "$1 $(state seq)" >> /tmp/phases.txt; allow_prompts; }
LAST_CHAT=0
arm() { LAST_CHAT=$(state chat); }
# Attend une nouvelle requête /api/chat, puis 6 s sans aucune requête en cours (réponse, titre, mémoire).
waitidle() {
  local timeout=${1:-240} start quiet=0
  start=$(date +%s)
  while [ "$(state chat)" -le "$LAST_CHAT" ]; do
    if [ $(( $(date +%s) - start )) -ge 60 ]; then echo "  (aucune nouvelle requête /api/chat)"; break; fi
    sleep 1
  done
  while [ $quiet -lt 6 ]; do
    if [ "$(state inflight)" = "0" ]; then quiet=$((quiet + 1)); else quiet=0; fi
    if [ $(( $(date +%s) - start )) -ge "$timeout" ]; then echo "  (délai dépassé : $(state inflight) requête(s) en cours)"; break; fi
    sleep 1
  done
  echo "  terminé en $(( $(date +%s) - start )) s"
}
close_settings() { AX_WINDOW=com_apple_SwiftUI_Settings_window /tmp/ax close >/dev/null; sleep 0.5; }
reset_ui() { allow_prompts; close_settings; activate; esc; }
focus_composer() { AX_WINDOW=main /tmp/ax click "" AXTextArea -1 >/dev/null || echo "  zone de saisie introuvable"; sleep 0.3; }
send() { focus_composer; paste "$1"; arm; enter; waitidle "${2:-300}"; }
new_chat() { reset_ui; key 'keystroke "n" using command down'; sleep 0.5; }
snapshot() { python3 "$TOOLS/snapshot.py" "$NOTES" "/tmp/notes-$1.json"; }
unchanged() { cmp -s "/tmp/notes-$1.json" "/tmp/notes-$2.json" && echo oui || echo non; }
# Dernière réponse enregistrée par l'app : modèle, texte, étapes et notes affichées.
last_reply() { python3 - "$DATA/conversations.json" "${1:-0}" <<'PY'
import json, sys
conversations = json.load(open(sys.argv[1]))
latest = max(conversations, key=lambda c: c["updatedAt"])
message = [m for m in latest["messages"] if m["role"] == "assistant"][-1]
print(json.dumps({"titre": latest["title"], "modele": message.get("model"), "texte": message["content"], "erreur": message.get("errorText"),
                  "etapes": [(s["kind"], s["detail"], s.get("resultCount")) for s in message.get("steps") or []],
                  "sources": [(s["tag"], s["title"], s.get("url")) for s in message.get("sources") or []]}, ensure_ascii=False))
PY
}
launch() { open "$APP"; sleep "${1:-12}"; allow_prompts; activate; }
quit() { activate; key 'keystroke "q" using command down'; sleep 4; pgrep -x OllamaChat >/dev/null && { sleep 5; pkill -x OllamaChat; }; }

echo "== Préparation"
swiftc -O "$TOOLS/ax.swift" -o /tmp/ax || exit 1
python3 -B "$TOOLS/make_reels.py" "$NOTES"
snapshot depart
(python3 "$TOOLS/proxy.py" > /tmp/proxy.out 2>&1 &)
(python3 "$TOOLS/searx.py" > /tmp/searx.out 2>&1 &)
# Toutes les connexions réseau de l'app, relevées en continu.
(while true; do pid=$(pgrep -x OllamaChat) && lsof -nP -a -p "$pid" -i 2>/dev/null | awk 'NR>1 {print $8, $9}' >> /tmp/connexions.txt; sleep 0.4; done &)
until [ -f /tmp/pull.done ]; do sleep 5; done
ollama list
df -h / | tail -1
sysctl -n hw.memsize | awk '{printf "Mémoire du Mac : %.2f Gio\n", $1/1073741824}'
fact memoire "$(sysctl -n hw.memsize)"
defaults write $ID serverURL -string "http://localhost:11435"
defaults write $ID webSearchProvider -string searxng
defaults write $ID searxngURL -string "http://localhost:8765"
defaults write $ID defaultModel -string "qwen3:1.7b"
defaults write $ID lastThinking -string on
if [ "$SCENARIO" = vrai ]; then source "$TOOLS/vrai.sh"; exit 0; fi

phase lancement "Lancement : rien n'est lu ni chargé"
launch 15
pgrep -x OllamaChat >/dev/null && echo "  app lancée" || echo "  L'APP NE TOURNE PAS"
fact lancement_charge "$(loaded)"
fact lancement_bouton "$(present "=Interroger mes réels" AXButton)"
shot 01-lancement

phase dossier "Premier clic : l'app demande le dossier"
ax click "=Interroger mes réels" AXButton
sleep 4
shot 02-choix-du-dossier
fact panneau "$(ax find "Vos notes seront lues" | head -1)"
ax dump > "$SMOKE/ax-panneau.txt"
ax click "=Choisir" AXButton || enter
sleep 3
allow_prompts
fact dossier "$(defaults export $ID - | plutil -extract reelsFolder raw -o - -)"
fact manquants "$(ax find "il faut encore télécharger" | head -1)"
fact manquants_envoi "$(state embed) index, $(state chat) réponses"
shot 03-modeles-manquants

phase telechargement "Téléchargement de bge-m3 depuis le bandeau, puis indexation"
# qwen3.5:9b (6,6 Go) ne tient pas dans les 7 Go de ce Mac : un petit modèle prend son nom.
ollama cp qwen3:1.7b qwen3.5:9b
# L'app relit la liste des modèles toutes les 20 s. Sans attendre, elle téléchargerait le vrai modèle.
for i in $(seq 1 90); do ax find "il faut encore télécharger bge-m3" | grep -qv "qwen3.5" && break; sleep 1; done
if ax find "il faut encore télécharger" | grep -q "qwen3.5"; then echo "  L'APP NE VOIT PAS LE PETIT MODÈLE : arrêt"; shot 04-arret; exit 1; fi
fact manquant_bge "$(ax find "il faut encore télécharger" | head -1)"
ax click "=Télécharger" AXButton
sleep 3
fact telechargement "$(ax find "Téléchargement de bge-m3" | head -1)"
shot 04-telechargement
for i in $(seq 1 600); do [ "$(state embed)" -gt 0 ] && break; sleep 1; done
for i in $(seq 1 40); do found=$(ax find "Indexation de vos réels" | head -1); [ -n "$found" ] && break; sleep 0.2; done
fact indexation "$found"
shot 05-indexation
arm; LAST_CHAT=-1; waitidle 400
fact index_octets "$(stat -f %z "$DATA/reels.index" 2>/dev/null)"
snapshot indexation
fact notes_apres_indexation "$(unchanged depart indexation)"

phase question "Une question : réponse, notes citées et liens"
send "Quelle farine pour des crêpes sans gluten, et combien de temps de repos ?" 400
shot 06-reponse
fact question_reponse "$(last_reply)"
fact question_titre "$(ax find "Notes citées" AXStaticText | head -1)"
fact question_lien "$(ax find "instagram.com/reel/EXcrepes01" | head -1)"
fact question_charge "$(loaded)"
fact question_reflexion "$(present "Réponse directe, sans réflexion préalable" AXButton)"
AX_WINDOW=main ax dump > "$SMOKE/ax-reponse.txt"

phase suite "Question de suite, comprise avec la précédente"
send "Et combien de temps de chaque côté dans la poêle ?" 400
fact suite_reponse "$(last_reply)"
shot 07-suite

phase web "La recherche web reste coupée"
fact web_bouton "$(ax find "Recherche web coupée" | head -1)"
key 'keystroke "i" using {command down, option down}'
sleep 1
fact web_apres_raccourci "$(present "Recherche web activée")"
ax click "Modèle utilisé pour cette conversation" >/dev/null; sleep 1.5
fact menu_modele "$(ax find "répond toujours avec" | head -1)"
shot 08-menu-modele
esc

phase absent "Sujet absent des notes"
new_chat
fact absent_mode "$(present "Les réponses s’appuient sur vos notes" AXButton)"
send "Que disent mes réels sur la plomberie ?" 400
fact absent_reponse "$(last_reply)"
shot 09-sujet-absent

phase changement "Une note ajoutée, une autre retirée : prises en compte à la question suivante"
cat > "$NOTES/Réparer une fuite.md" <<'NOTE'
---
title: "Réparer une fuite sous l'évier"
auteur: "@bricole_demo"
url: https://www.instagram.com/reel/EXfuite99/
---
Coupe l'eau, dévisse le siphon, change le joint et resserre à la main.
NOTE
rm "$NOTES/Jardin/EXtomat22.md"
snapshot modifie
new_chat
send "Comment réparer une fuite sous l'évier ?" 400
fact changement_reponse "$(last_reply)"
shot 10-note-ajoutee
new_chat
send "Comment faire pousser des tomates cerises en pot ?" 400
fact retrait_reponse "$(last_reply)"

phase refus "Ollama refuse le modèle, faute de mémoire (réponse rejouée par le relais)"
new_chat
send "REFUS-MEMOIRE Que faire à Lisbonne ?" 200
fact refus_reponse "$(last_reply)"
fact refus_ecran "$(ax find "Ce modèle demande" | head -1)"
shot 10b-refus

phase mode-coupe "Mode coupé dans une conversation qui a consulté des notes"
new_chat
send "Comment régler la hauteur de ma selle de vélo ?" 400
fact selle_reponse "$(last_reply)"
ax click "Les réponses s’appuient sur vos notes" AXButton
sleep 1
fact coupe_mode "$(present "=Interroger mes réels" AXButton)"
fact coupe_web "$(ax find "Recherche web coupée" | head -1)"
send "Résume ta réponse en une phrase." 300
fact coupe_reponse "$(last_reply)"
shot 11-mode-coupe

phase reglages "Onglet « Mes réels » des réglages"
key 'keystroke "," using command down'; sleep 2
ax click "=Mes réels" AXButton >/dev/null; sleep 2
fact reglages_dossier "$(AX_WINDOW=com_apple_SwiftUI_Settings_window ax find "Downloads/Mes" | head -1)"
fact reglages_notes "$(AX_WINDOW=com_apple_SwiftUI_Settings_window ax find "mises à jour" | head -1)"
AX_WINDOW=com_apple_SwiftUI_Settings_window ax dump > "$SMOKE/ax-reglages.txt"
shot 12-reglages
close_settings

phase etroit "Fenêtre la plus petite : boutons en icônes seules"
new_chat
ax find "=Interroger mes réels" AXButton >/dev/null && ax click "=Interroger mes réels" AXButton
sleep 1
osascript -e 'tell application "System Events" to tell process "OllamaChat" to set size of window 1 to {760, 520}' >/dev/null
sleep 1.5
shot 13-fenetre-etroite
AX_WINDOW=main ax dump > "$SMOKE/ax-etroit.txt"
osascript -e 'tell application "System Events" to tell process "OllamaChat" to set size of window 1 to {1180, 780}' >/dev/null
sleep 1

phase relance "Relance : rien de chargé, index conservé"
for m in bge-m3 qwen3.5:9b qwen3:1.7b; do curl -s http://localhost:11434/api/generate -d "{\"model\":\"$m\",\"keep_alive\":0}" >/dev/null; done
quit
launch 12
fact relance_charge "$(loaded)"
fact relance_embed_avant "$(state embed)"
new_chat
ax find "=Interroger mes réels" AXButton >/dev/null && ax click "=Interroger mes réels" AXButton
sleep 4
allow_prompts
fact relance_embed_apres_clic "$(state embed)"
fact relance_charge_apres_clic "$(loaded)"
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true'
send "Que faire à Lisbonne ?" 400
fact relance_reponse "$(last_reply)"
shot 14-sombre
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to false'

phase distant "Ollama sur une autre machine : refus"
LAN=$(ipconfig getifaddr en0 || ipconfig getifaddr en1)
(PROXY_BIND="$LAN" PROXY_PORT=11436 PROXY_LOG=/tmp/distant.jsonl PROXY_STATE=/tmp/distant_state.json python3 "$TOOLS/proxy.py" > /tmp/proxy2.out 2>&1 &)
sleep 1
quit
defaults write $ID serverURL -string "http://$LAN:11436"
launch 15
fact distant_connecte "$(python3 -c 'import json; print(json.load(open("/tmp/distant_state.json"))["seq"])' 2>/dev/null)"
fact distant_bandeau "$(ax find "Vos réels ne quittent pas ce Mac" | head -1)"
shot 15-ollama-distant
focus_composer; paste "Que faire à Lisbonne ?"; enter; sleep 5
fact distant_requetes "$(python3 -c 'import json; s = json.load(open("/tmp/distant_state.json")); print(s["chat"], "réponses,", s["embed"], "index")')"
quit
defaults write $ID serverURL -string "http://localhost:11435"
launch 12

phase oubli "« Oublier ce dossier » : l'index disparaît, pas les notes"
key 'keystroke "," using command down'; sleep 2
ax click "=Mes réels" AXButton >/dev/null; sleep 1.5
ax click "=Oublier ce dossier" AXButton; sleep 3
fact oubli_index "$([ -e "$DATA/reels.index" ] && echo présent || echo effacé)"
fact oubli_dossier "$(defaults read $ID reelsFolder 2>/dev/null || echo aucun)"
shot 16-dossier-oublie
close_settings
snapshot fin
fact notes_fin "$(unchanged modifie fin)"
fact notes_nombre "$(find "$NOTES" -type f | wc -l | tr -d ' ')"
fact attributs "$(xattr -r "$NOTES" 2>/dev/null | awk -F': ' '{print $NF}' | sort | uniq -c | tr '\n' ' ')"
quit
cp "$DATA/conversations.json" "$SMOKE/conversations.json"

echo; echo "== Rapport"
python3 "$TOOLS/report.py" "$SMOKE"
