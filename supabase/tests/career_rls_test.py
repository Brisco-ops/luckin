#!/usr/bin/env python3
"""Test des droits du compte délégué (« pipeline »). À lancer APRÈS security_fixes.sql et career.sql.
   OWNER_ID=<uuid propriétaire> PIPELINE_EMAIL=… PIPELINE_PASSWORD=… python3 -I supabase/tests/career_rls_test.py
Identifiants lus dans l'environnement (jamais écrits ici). Crée puis supprime une ligne « __rls_test__ ».
Prérequis : la ligne career_delegates (propriétaire → délégué) existe."""
import json, os, ssl, sys, urllib.request, urllib.error

# certificats : ceux du système (le Python de python.org n'en embarque pas toujours) ; la vérification reste active
CTX = ssl.create_default_context(cafile='/etc/ssl/cert.pem') if os.path.exists('/etc/ssl/cert.pem') else ssl.create_default_context()

URL = 'https://uuekwjieeswcipzkucjb.supabase.co'
KEY = 'sb_publishable_f8pBWkJT7N1jF7Sk6MEHtA_muuheuqS'
OWNER = os.environ.get('OWNER_ID'); EMAIL = os.environ.get('PIPELINE_EMAIL') or os.environ.get('DELEGATE_EMAIL'); PW = os.environ.get('PIPELINE_PASSWORD') or os.environ.get('DELEGATE_PASSWORD')
if not (OWNER and EMAIL and PW):
    sys.exit('Variables manquantes : OWNER_ID, PIPELINE_EMAIL, PIPELINE_PASSWORD')

def http(method, path, body=None, token=KEY, prefer=None, base='/rest/v1/'):
    h = {'apikey': KEY, 'authorization': 'Bearer ' + token, 'content-type': 'application/json'}
    if prefer: h['prefer'] = prefer
    req = urllib.request.Request(URL + base + path, method=method, headers=h, data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(req, timeout=20, context=CTX) as r: status, raw = r.status, r.read()
    except urllib.error.HTTPError as e: status, raw = e.code, e.read()
    try: js = json.loads(raw) if raw else None
    except ValueError: js = None
    return status, js

st, js = http('POST', 'token?grant_type=password', {'email': EMAIL, 'password': PW}, base='/auth/v1/')
if st != 200 or not js.get('access_token'): sys.exit('Connexion du délégué impossible : %s' % (js,))
TOKEN, ME = js['access_token'], js['user']['id']
api = lambda m, p, b=None, prefer=None, token=None: http(m, p, b, token or TOKEN, prefer)
REP = 'return=representation'

fails = 0
def check(name, ok, info=''):
    global fails
    print(('OK    ' if ok else 'ÉCHEC ') + name + ('' if ok else '  <- ' + str(info)[:200]))
    if not ok: fails += 1
denied = lambda r: r[0] >= 400 or (isinstance(r[1], list) and len(r[1]) == 0)

# 1. lecture / écriture sur les 8 tables career_*
for t in ['career_applications','career_interviews','career_followups','career_contacts','career_contact_links','career_target_accounts','career_pipeline_log','career_learned_rules']:
    r = api('GET', t + '?select=id&limit=1'); check('lecture ' + t, r[0] == 200, r)
r = api('POST', 'career_applications', {'user_id': OWNER, 'company': '__rls_test__', 'role': 'test'}, REP)
app = r[1][0]['id'] if r[0] == 201 and r[1] else None
check('écriture : créer une candidature pour le propriétaire', app, r)
if app:
    r = api('PATCH', 'career_applications?id=eq.' + app, {'pipeline_status': 'trouvee', 'family': 'A', 'score': 7}, REP)
    check('écriture : modifier pipeline_status, family, score', r[0] == 200 and r[1] and r[1][0]['score'] == 7, r)
    r = api('POST', 'career_pipeline_log', {'user_id': OWNER, 'application_id': app, 'to_status': 'trouvee', 'agent': 'test', 'written_by': OWNER}, REP)
    check('journal : ajout accepté, written_by = le délégué (non falsifiable)', r[0] == 201 and r[1] and r[1][0]['written_by'] == ME, r)
    lid = r[1][0]['id'] if r[0] == 201 and r[1] else 'x'
    check('journal : modification refusée', denied(api('PATCH', 'career_pipeline_log?id=eq.' + lid, {'agent': 'x'}, REP)))
    check('journal : suppression refusée', denied(api('DELETE', 'career_pipeline_log?id=eq.' + lid, None, REP)))
    r = api('DELETE', 'career_applications?id=eq.' + app, None, REP)
    check('écriture : supprimer la ligne de test', r[0] == 200 and r[1] and len(r[1]) == 1, r)

# 2. refus : écrire pour un compte qui n'a pas délégué
OTHER = '00000000-0000-4000-8000-000000000001'
r = api('POST', 'career_applications', {'user_id': OTHER, 'company': '__rls_test__'}, REP)
check('refus : écrire pour un compte qui n’a pas délégué', r[0] >= 400, r)

# 3. refus : tout ce qui n'est pas career_*
own = {'user_data','user_data_history','pay_tokens','pay_inbox','push_subs','sleep_probe'}
for t in ['user_data','user_data_history','profiles','groups','group_members','daily_share','pay_tokens','pay_inbox','push_subs','invites','agenda_share','cheers','sleep_probe']:
    q = t + '?select=*&limit=5' + ('&user_id=eq.' + OWNER if t in own else '')
    r = api('GET', q); check('refus : aucune ligne du propriétaire dans ' + t, denied(r), r)
check('refus : écrire dans user_data pour le propriétaire', api('POST', 'user_data', {'user_id': OWNER, 'data': {'settings': {}}}, REP)[0] >= 400)
check('refus : modifier user_data du propriétaire', denied(api('PATCH', 'user_data?user_id=eq.' + OWNER, {'data': {'settings': {}}}, REP)))

# 4. career_delegates et career_backup fermés au délégué
check('refus : lire career_delegates', denied(api('GET', 'career_delegates?select=*')))
check('refus : s’autoriser sur un autre compte', api('POST', 'career_delegates', {'owner': OTHER, 'delegate': ME}, REP)[0] >= 400)
check('refus : s’ajouter soi-même chez le propriétaire', api('POST', 'career_delegates', {'owner': OWNER, 'delegate': ME}, REP)[0] >= 400)
check('refus : lire career_backup du propriétaire', denied(api('GET', 'career_backup?select=id&user_id=eq.' + OWNER)))
check('refus : écrire dans career_backup', api('POST', 'career_backup', {'user_id': OWNER, 'data': {}}, REP)[0] >= 400)

# 5. bucket brain
r = http('POST', 'object/list/brain', {'prefix': OWNER + '/', 'limit': 5}, TOKEN, base='/storage/v1/')
check('refus : bucket brain du propriétaire', not (isinstance(r[1], list) and r[1]), r)

# 6. sans connexion (clé publique seule)
check('sans connexion : career_applications refusé ou vide', denied(api('GET', 'career_applications?select=id&limit=1', token=KEY)))
for fn, body in [('delete_me', {}), ('join_group', {'invite': 'ABCDEF'}), ('is_groupmate', {'other': OWNER})]:
    r = http('POST', 'rpc/' + fn, body, KEY)
    check('sans connexion : appel de %s refusé' % fn, r[0] in (401, 403) or (r[0] >= 400 and 'permission denied' in json.dumps(r[1]).lower()), r)
# le déclencheur n'est appelable par personne, connecté ou non
for who, tok in [('sans connexion', KEY), ('connecté', TOKEN)]:
    r = http('POST', 'rpc/keep_user_data_history', {}, tok)
    check('%s : appel de keep_user_data_history refusé' % who, r[0] >= 400, r)

print('\n%s' % ('%d échec(s)' % fails if fails else 'Tout est conforme.'))
sys.exit(1 if fails else 0)
