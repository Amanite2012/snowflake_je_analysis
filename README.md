# Revue des écritures comptables sur Snowflake (ISA 240)

![Snowflake](https://img.shields.io/badge/Snowflake-SQL-29B5E8?logo=snowflake&logoColor=white)
![Streamlit](https://img.shields.io/badge/Streamlit_in_Snowflake-app-FF4B4B?logo=streamlit&logoColor=white)
![Cortex AI](https://img.shields.io/badge/Cortex_AI-AI__COMPLETE-6E56CF)

Tests automatisés sur les écritures de journal (*journal entry testing*), tels que la norme
**ISA 240** les demande face au risque de contournement des contrôles par la direction.
Tout tourne dans Snowflake : le grand livre est chargé et contrôlé en SQL, chaque test est une
vue, la loi de Benford est calculée en SQL, Cortex AI aide à lire les pièces signalées, et une
application **Streamlit in Snowflake** permet à l'auditeur de trier les alertes et d'enregistrer sa revue.

![Onglet Alertes : pièces classées par nombre de tests déclenchés](docs/screenshots/alertes.png)

## En bref

- **5 tests** sur les lignes d'écriture, regroupés ensuite **par pièce** : une pièce est l'unité que l'auditeur revoit.
- **566 pièces signalées** par au moins un test, classées par nombre de tests cumulés, puis par nombre de tests de sévérité HIGH, puis par montant.
- **Loi de Benford** sur 49 583 montants : MAD de 0,0018, soit une conformité forte.
- **Cortex AI** (`AI_COMPLETE`) rédige une note de lecture pour chaque pièce. La conclusion reste à l'auditeur et elle est enregistrée dans la table `AUDIT_REVIEWS`.

## Fonctionnement

```mermaid
flowchart LR
    CSV["Grand livre (CSV)"] --> STAGE["@ledger_stage"]
    STAGE -->|"COPY INTO + contrôles"| JE[("JOURNAL_ENTRIES")]
    JE --> TESTS["Vues de tests<br/>V_TEST_* · V_AUDIT_TESTS"]
    JE --> JOURS["V_TEST_JOURS<br/>+ JOURS_FERIES"]
    JE --> BEN["Loi de Benford"]
    TESTS --> UI["Vues V_UI_*"]
    JOURS --> UI
    BEN --> UI
    UI --> APP["Streamlit in Snowflake"]
    APP -->|"AI_COMPLETE"| CORTEX["Cortex AI"]
    APP -->|"revues"| REV[("AUDIT_REVIEWS")]
```

## Les tests

| Code | Ce que le test signale | Pourquoi c'est un signal | Sévérité |
|---|---|---|---|
| `ROUND_AMOUNT` | Montant multiple de 1 000 €, d'au moins 10 000 € | Un montant rond évoque une estimation ou un montant fixé à la main ; ISA 240 cite les nombres ronds | HIGH |
| `BELOW_THRESHOLD` | Montant entre 95 % et 100 % du seuil d'approbation (5 000 €) | Ajuster un montant pour rester sous le seuil évite l'approbation | HIGH |
| `RARE_ACCOUNT` | Compte parmi les 5 % les moins mouvementés | Un compte peu utilisé est moins surveillé ; ISA 240 cite les comptes inhabituels | HIGH |
| `WEEKEND` | Écriture comptabilisée un samedi ou un dimanche (date comptable) | Comptabilisation en dehors du calendrier de travail | MEDIUM |
| `JOURS_NON_OUVRES` | Saisie manuelle un jour férié, le week-end, avant 7 h ou à partir de 21 h | Saisie faite quand personne n'est là pour la contrôler | MEDIUM |

Les quatre premiers tests sont dans [`sql/04_audit_tests.sql`](sql/04_audit_tests.sql), qui
contient aussi un test `OUT_OF_HOURS` non affiché dans l'application.
`JOURS_NON_OUVRES` est dans [`sql/05_non_working_days_test.sql`](sql/05_non_working_days_test.sql) :
il travaille au niveau de la pièce, ignore les traitements automatiques (utilisateurs `BATCH…`)
et s'appuie sur une table des jours fériés français 2025-2026.

### Loi de Benford

[`sql/06_benford.sql`](sql/06_benford.sql) compare la fréquence du premier chiffre des montants
(10 € et plus) à la loi de Benford, P(d) = log10(1 + 1/d) :

- un **Z-score** par chiffre, avec correction de continuité, signale les chiffres dont l'écart dépasse le hasard (z > 1,96) ;
- le **MAD** (écart absolu moyen sur les 9 chiffres) donne le diagnostic global, avec les seuils de Nigrini (0,006 / 0,012 / 0,015).

Les deux mesures se complètent. Sur près de 50 000 montants, le Z-score signale des écarts
minimes : le chiffre 1 ressort à 30,51 % contre 30,10 % attendus (z = 1,98). Le MAD, qui ne dépend
pas de la taille de l'échantillon, reste à 0,0018, soit une conformité forte.

![Onglet Benford : fréquences observées et loi de Benford](docs/screenshots/benford.png)

### Cortex AI

- **Dans l'application**, l'onglet *Fiche pièce* envoie à `AI_COMPLETE` les lignes de la pièce et les tests déclenchés. Le modèle doit dire ce que l'opération semble être, si les libellés sont cohérents avec les comptes, et quels justificatifs demander, sans conclure à une fraude. Trois modèles au choix : `mistral-large2`, `claude-haiku-4-5`, `llama3.1-8b`.
- **[`sql/02_cortex_check.sql`](sql/02_cortex_check.sql)** vérifie que Cortex répond, y compris pour un modèle servi depuis une autre région, et teste une sortie structurée (`response_format`).
- **[`sql/explorations/`](sql/explorations/)** contient deux essais de classification des libellés : niveau de risque (LOW / MEDIUM / HIGH) et cohérence entre le compte et le libellé (NORMAL / VAGUE / INCOHERENT).

## L'application

[`app/streamlit_app.py`](app/streamlit_app.py) s'exécute dans Snowflake (Streamlit in Snowflake).
Le panneau latéral filtre par test et par sévérité.

| Onglet | Contenu |
|---|---|
| **Vue d'ensemble** | Lignes et pièces analysées, pièces signalées, pièces revues ; pièces signalées par test ; répartition des pièces par nombre de tests cumulés |
| **Alertes** | Une ligne par pièce, classée par nombre de tests, tests HIGH puis montant ; filtres sur le nombre de tests et le montant ; masquage des pièces déjà revues ; export CSV |
| **Benford** | MAD, diagnostic global, graphique observé / attendu, Z-score par chiffre |
| **Fiche pièce** | Lignes de la pièce, tests déclenchés, analyse Cortex, formulaire de revue (*Justifiée*, *À investiguer*, *Faux positif*) et historique des revues |

## Structure du dépôt

```
snowflake_je_analysis/
├── app/
│   └── streamlit_app.py                  # application Streamlit in Snowflake
├── docs/
│   └── screenshots/                      # captures de l'application
└── sql/
    ├── 01_setup.sql                      # warehouse et resource monitor
    ├── 02_cortex_check.sql               # vérification de Cortex AI
    ├── 03_load_data.sql                  # stage, table, chargement et contrôles
    ├── 04_audit_tests.sql                # tests et vue de consolidation V_AUDIT_TESTS
    ├── 05_non_working_days_test.sql      # jours fériés, week-ends, horaires
    ├── 06_benford.sql                    # loi de Benford
    ├── 07_ui_views.sql                   # vues lues par l'application
    └── explorations/
        ├── audit_tests_parametrized.sql          # variante paramétrée des tests
        ├── cortex_label_risk.sql                 # risque d'un libellé
        └── cortex_label_account_consistency.sql  # cohérence compte / libellé
```

## Reproduire le projet

**Prérequis** : un compte Snowflake (un compte d'essai suffit), le rôle `ACCOUNTADMIN` pour
créer le resource monitor, et Cortex AI disponible dans la région du compte ou le routage
inter-régions activé (`CORTEX_ENABLED_CROSS_REGION`).

1. **`sql/01_setup.sql`** crée le warehouse `AUDIT_WH` (X-Small, arrêt après 60 s d'inactivité) et le resource monitor `RM_TRIAL` (20 crédits par mois).
2. **`sql/02_cortex_check.sql`** vérifie que Cortex répond.
3. **`sql/03_load_data.sql`** crée la base `AUDIT_DEMO`, le schéma `LEDGER`, le format de fichier et le stage. Déposer le CSV dans `@ledger_stage`, puis lancer la suite du script : `COPY INTO` en mode validation, chargement réel, puis contrôles.
4. **`sql/04` à `sql/06`**, dans le contexte `AUDIT_DEMO.LEDGER` avec le warehouse `AUDIT_WH`.
5. **`sql/07_ui_views.sql`** crée les objets lus et écrits par l'application (`V_UI_ALERTES`, `V_UI_BENFORD`, `V_UI_DERNIERE_REVUE`, `AUDIT_REVIEWS`).
6. Créer une application Streamlit in Snowflake dans `AUDIT_DEMO.LEDGER`, avec le warehouse `AUDIT_WH`, à partir de `app/streamlit_app.py`. Dépendances : `streamlit`, `pandas`, `altair`.

### Format du fichier chargé

Le fichier CSV n'est pas inclus dans le dépôt. Il est séparé par des virgules, avec une ligne d'en-tête :

| Colonne | Type | Description |
|---|---|---|
| `entry_id` | `NUMBER(10,0)` | Identifiant de la ligne |
| `piece_id` | `VARCHAR(20)` | Numéro de pièce |
| `posting_date` | `DATE` | Date comptable |
| `entry_ts` | `TIMESTAMP_NTZ` | Date et heure de saisie |
| `account_number` | `VARCHAR(10)` | Numéro de compte, en texte pour garder les zéros |
| `account_label` | `VARCHAR(100)` | Intitulé du compte |
| `amount` | `NUMBER(15,2)` | Montant |
| `debit_credit` | `CHAR(1)` | `D` ou `C` |
| `user_id` | `VARCHAR(30)` | Utilisateur ayant saisi l'écriture |
| `label` | `VARCHAR(255)` | Libellé de l'écriture |
| `is_manual` | `BOOLEAN` | Saisie manuelle ou automatique |

![Le projet dans un workspace Snowflake](docs/screenshots/workspace.png)

## Choix techniques

- **Types** : montants en `NUMBER(15,2)` et jamais en `FLOAT`, pour éviter les erreurs d'arrondi ; numéros de compte en texte, pour garder les zéros de tête.
- **Chargement contrôlé** : un `COPY INTO` en `VALIDATION_MODE = RETURN_ERRORS` liste les erreurs sans rien écrire, le chargement réel s'arrête à la première ligne invalide, puis deux contrôles vérifient l'exhaustivité (nombre de lignes) et l'équilibre débit / crédit de chaque pièce.
- **La pièce comme unité de revue** : les tests portent sur les lignes, l'application les regroupe par pièce. Une pièce qui cumule plusieurs tests passe en tête de liste.
- **Cortex encadré** : le nom du modèle vient d'une liste fermée, car il est inséré dans le SQL ; le prompt est passé en paramètre lié (`?`). Toutes les requêtes de l'application qui reçoivent une saisie utilisent des paramètres liés.
- **Revue tracée** : chaque revue est ajoutée à `AUDIT_REVIEWS` sans écraser les précédentes, ce qui garde l'historique ; la dernière revue de chaque pièce est lue dans une vue.
- **Coûts** : warehouse X-Small arrêté après 60 s, resource monitor plafonné à 20 crédits, lectures mises en cache 10 minutes dans l'application.
- **Rôles** : `01_setup.sql` crée les objets avec `SYSADMIN` et réserve `ACCOUNTADMIN` aux réglages du compte.

## Limites et pistes d'amélioration

- `WEEKEND` (date comptable) et `JOURS_NON_OUVRES` (date de saisie) peuvent signaler le même fait, ce qui compte deux tests pour une même pièce. Une pondération des tests rendrait le classement plus juste.
- Certains seuils sont écrits dans les vues (5 % des comptes, horaires). La variante [`sql/explorations/audit_tests_parametrized.sql`](sql/explorations/audit_tests_parametrized.sql) les regroupe dans une table de paramètres et ajoute un test « utilisateur inhabituel ».
- La table des jours fériés est saisie à la main pour 2025 et 2026.
- Le resource monitor ne suit que les warehouses ; la consommation de Cortex se suit à part, avec un budget.
- Les requêtes d'exploration Cortex appellent le modèle une fois par ligne : sur tout le grand livre, il vaut mieux les limiter à un échantillon ou aux pièces déjà signalées.
