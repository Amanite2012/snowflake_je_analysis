"""Projet C — revue des écritures comptables (ISA 240), Streamlit in Snowflake."""
import os

import altair as alt
import pandas as pd
import streamlit as st

st.set_page_config(page_title="Projet C — Revue des écritures", layout="wide")

SCHEMA = "AUDIT_DEMO.LEDGER"
MODELES_CORTEX = ["mistral-large2", "claude-haiku-4-5", "llama3.1-8b"]
STATUTS = ["Justifiée", "À investiguer", "Faux positif"]


# ---------------------------------------------------------------- connexion
def get_session():
    """Session Snowpark : st.connection (comme le code de départ de Snowflake), get_active_session en secours."""
    try:
        return st.connection("snowflake", ttl=os.getenv("SNOWFLAKE_CONNECTION_TTL")).session()
    except Exception:
        from snowflake.snowpark.context import get_active_session
        return get_active_session()


session = get_session()


@st.cache_data(ttl=600, show_spinner="Requête Snowflake…")
def lire(sql: str, params: tuple = ()) -> pd.DataFrame:
    """Lecture mise en cache 10 minutes : les tests ne changent pas d'un clic à l'autre."""
    return session.sql(sql, params=list(params) or None).to_pandas()


def lire_frais(sql: str, params: tuple = ()) -> pd.DataFrame:
    """Lecture sans cache, pour ce que l'app vient peut-être d'écrire (les revues)."""
    return session.sql(sql, params=list(params) or None).to_pandas()


def fmt(n) -> str:
    return f"{int(n):,}".replace(",", " ")


def par_piece(df: pd.DataFrame) -> pd.DataFrame:
    """Passe des lignes signalées aux pièces : une pièce = une écriture à revoir."""
    df = df.assign(TEST_HIGH=df["TEST_CODE"].where(df["SEVERITE"] == "HIGH"))
    return (
        df.groupby("PIECE_ID")
        .agg(
            SAISIE=("ENTRY_TS", "min"),
            UTILISATEUR=("USER_ID", "first"),
            MONTANT_PIECE=("MONTANT_PIECE", "first"),
            NB_TESTS=("TEST_CODE", "nunique"),
            NB_TESTS_HIGH=("TEST_HIGH", "nunique"),
            TESTS=("TEST_CODE", lambda s: ", ".join(sorted(s.unique()))),
        )
        .reset_index()
    )


def analyse_cortex(modele: str, piece: str, lignes: pd.DataFrame, motifs: pd.DataFrame) -> str:
    """Demande à Cortex une note de lecture ; la conclusion reste à l'auditeur."""
    if modele not in MODELES_CORTEX:  # le nom du modèle est inséré dans le SQL : liste fermée
        raise ValueError(modele)
    detail = "\n".join(
        f"- {r.ACCOUNT_NUMBER} {r.ACCOUNT_LABEL} | {r.DEBIT_CREDIT} {float(r.AMOUNT):.2f} € | libellé : {r.LABEL}"
        for r in lignes.itertuples()
    )
    tests = "\n".join(f"- {r.TEST_CODE} ({r.SEVERITE}) : {r.MOTIF}" for r in motifs.itertuples())
    prompt = (
        "Tu assistes un auditeur financier qui applique la norme ISA 240. "
        f"La pièce {piece}, saisie le {lignes['ENTRY_TS'].min()} par {lignes['USER_ID'].iloc[0]}, "
        "a été signalée par des tests automatiques.\n\n"
        f"Lignes :\n{detail}\n\nTests déclenchés :\n{tests}\n\n"
        "Réponds en français, en 6 lignes au plus : "
        "1) ce que l'opération semble être ; "
        "2) si les libellés sont cohérents avec les comptes ; "
        "3) les justificatifs à demander. "
        "Ne conclus pas à une fraude : c'est le rôle de l'auditeur."
    )
    sql = f"SELECT AI_COMPLETE('{modele}', ?) AS REPONSE"
    return session.sql(sql, params=[prompt]).collect()[0]["REPONSE"]


# ---------------------------------------------------------------- données
try:
    alertes = lire(f"SELECT * FROM {SCHEMA}.V_UI_ALERTES")
    population = lire(
        f"SELECT COUNT(*) AS NB_LIGNES, COUNT(DISTINCT PIECE_ID) AS NB_PIECES FROM {SCHEMA}.JOURNAL_ENTRIES"
    )
except Exception as e:
    st.error(f"Lecture impossible dans {SCHEMA} : as-tu exécuté sql/07_ui_views.sql ?")
    st.exception(e)
    st.stop()

nb_lignes = int(population.loc[0, "NB_LIGNES"])
nb_pieces = int(population.loc[0, "NB_PIECES"])
alertes["PIECE_ID"] = alertes["PIECE_ID"].astype(str)
revues = lire_frais(f"SELECT PIECE_ID, STATUT FROM {SCHEMA}.V_UI_DERNIERE_REVUE")
revues["PIECE_ID"] = revues["PIECE_ID"].astype(str)

# ---------------------------------------------------------------- en-tête et filtres
st.title("Revue des écritures comptables")
st.caption("Projet C · tests ISA 240 sur AUDIT_DEMO.LEDGER · Streamlit in Snowflake")

st.sidebar.header("Filtres")
tests_dispo = sorted(alertes["TEST_CODE"].unique())
tests_sel = st.sidebar.multiselect("Tests", tests_dispo, default=tests_dispo)
sev_dispo = sorted(alertes["SEVERITE"].unique())
sev_sel = st.sidebar.multiselect("Sévérité", sev_dispo, default=sev_dispo)
if st.sidebar.button("Recharger les données"):
    lire.clear()
    st.rerun()

alertes_f = alertes[alertes["TEST_CODE"].isin(tests_sel) & alertes["SEVERITE"].isin(sev_sel)]
pieces_f = par_piece(alertes_f)

onglet_vue, onglet_alertes, onglet_benford, onglet_fiche = st.tabs(
    ["Vue d'ensemble", "Alertes", "Benford", "Fiche pièce"]
)

# ---------------------------------------------------------------- 1. vue d'ensemble
with onglet_vue:
    nb_revues = int(revues["PIECE_ID"].isin(pieces_f["PIECE_ID"]).sum())
    c1, c2, c3, c4 = st.columns(4)
    c1.metric("Lignes analysées", fmt(nb_lignes))
    c2.metric("Pièces analysées", fmt(nb_pieces))
    c3.metric(
        "Pièces signalées",
        fmt(len(pieces_f)),
        f"{100 * len(pieces_f) / max(nb_pieces, 1):.1f} % de la population",
        delta_color="off",
    )
    c4.metric("Pièces revues", f"{nb_revues} / {len(pieces_f)}")

    par_test = (
        alertes_f.groupby("TEST_CODE")
        .agg(LIGNES=("ENTRY_ID", "count"), PIECES=("PIECE_ID", "nunique"))
        .reset_index()
    )
    par_test["PCT_PIECES"] = (100 * par_test["PIECES"] / max(nb_pieces, 1)).round(1)
    par_test = par_test.sort_values("PIECES", ascending=False)

    gauche, droite = st.columns(2)
    with gauche:
        st.subheader("Pièces signalées par test")
        st.altair_chart(
            alt.Chart(par_test)
            .mark_bar()
            .encode(
                x=alt.X("PIECES:Q", title="Pièces signalées"),
                y=alt.Y("TEST_CODE:N", sort="-x", title=None),
                tooltip=["TEST_CODE", "PIECES", "LIGNES", "PCT_PIECES"],
            )
        )
        st.dataframe(
            par_test,
            hide_index=True,
            column_config={
                "TEST_CODE": "Test",
                "LIGNES": "Lignes",
                "PIECES": "Pièces",
                "PCT_PIECES": st.column_config.NumberColumn("% des pièces", format="%.1f"),
            },
        )
    with droite:
        st.subheader("Pièces par nombre de tests cumulés")
        cumul = pieces_f["NB_TESTS"].value_counts().sort_index().rename_axis("NB_TESTS").reset_index(name="PIECES")
        st.altair_chart(
            alt.Chart(cumul)
            .mark_bar()
            .encode(
                x=alt.X("NB_TESTS:O", title="Tests déclenchés sur la pièce"),
                y=alt.Y("PIECES:Q", title="Pièces"),
                tooltip=["NB_TESTS", "PIECES"],
            )
        )
        st.caption("Une pièce qui cumule plusieurs tests passe en tête de la liste de l'onglet Alertes.")

# ---------------------------------------------------------------- 2. alertes
with onglet_alertes:
    c1, c2, c3 = st.columns(3)
    min_tests = c1.number_input(
        "Tests déclenchés (minimum)", min_value=1, max_value=max(1, len(tests_sel)), value=1
    )
    montant_min = c2.number_input("Montant de la pièce (minimum, €)", min_value=0, value=0, step=1000)
    masquer = c3.checkbox("Masquer les pièces déjà revues")

    pieces = pieces_f.merge(revues, on="PIECE_ID", how="left")
    pieces = pieces[(pieces["NB_TESTS"] >= min_tests) & (pieces["MONTANT_PIECE"] >= montant_min)]
    if masquer:
        pieces = pieces[pieces["STATUT"].isna()]
    pieces = pieces.sort_values(["NB_TESTS", "NB_TESTS_HIGH", "MONTANT_PIECE"], ascending=False)

    st.write(f"**{fmt(len(pieces))} pièces** correspondent aux filtres.")
    st.dataframe(
        pieces,
        hide_index=True,
        column_config={
            "PIECE_ID": "Pièce",
            "SAISIE": st.column_config.DatetimeColumn("Saisie", format="DD/MM/YYYY HH:mm"),
            "UTILISATEUR": "Utilisateur",
            "MONTANT_PIECE": st.column_config.NumberColumn("Montant (€)", format="%.2f"),
            "NB_TESTS": "Tests",
            "NB_TESTS_HIGH": "Tests HIGH",
            "TESTS": "Détail",
            "STATUT": "Revue",
        },
    )
    st.download_button(
        "Exporter en CSV",
        pieces.to_csv(index=False, sep=";").encode("utf-8-sig"),
        file_name="pieces_signalees.csv",
        mime="text/csv",
    )

# ---------------------------------------------------------------- 3. benford
with onglet_benford:
    benford = lire(f"SELECT * FROM {SCHEMA}.V_UI_BENFORD ORDER BY FIRST_DIGIT")
    c1, c2, c3 = st.columns(3)
    c1.metric("MAD", f"{float(benford['MAD'].iloc[0]):.4f}")
    c2.metric("Diagnostic global", benford["DIAGNOSTIC_GLOBAL"].iloc[0])
    c3.metric("Montants testés", fmt(benford["NBR_OCCURRENCES"].sum()))

    base = alt.Chart(benford).encode(x=alt.X("FIRST_DIGIT:O", title="Premier chiffre"))
    barres = base.mark_bar().encode(
        y=alt.Y("PCT_OBSERVE:Q", title="% des montants"),
        color=alt.Color(
            "DIAGNOSTIC_CHIFFRE:N",
            title=None,
            scale=alt.Scale(domain=["Conforme", "Écart significatif"], range=["#8DA9C4", "#D1495B"]),
        ),
        tooltip=["FIRST_DIGIT", "PCT_OBSERVE", "PCT_BENFORD", "ECART_PTS", "Z_SCORE"],
    )
    courbe = base.mark_line(point=True, color="#555555").encode(y="PCT_BENFORD:Q")
    st.altair_chart(barres + courbe)
    st.caption("Barres : fréquences observées. Ligne : loi de Benford, P(d) = log10(1 + 1/d).")
    st.dataframe(
        benford[["FIRST_DIGIT", "NBR_OCCURRENCES", "PCT_OBSERVE", "PCT_BENFORD", "ECART_PTS", "Z_SCORE", "DIAGNOSTIC_CHIFFRE"]],
        hide_index=True,
    )

# ---------------------------------------------------------------- 4. fiche pièce
with onglet_fiche:
    if pieces.empty:
        st.info("Aucune pièce ne correspond aux filtres de l'onglet Alertes.")
    else:
        piece = st.selectbox("Pièce à examiner (dans l'ordre de l'onglet Alertes)", pieces["PIECE_ID"].tolist())
        lignes = lire(
            "SELECT ENTRY_ID, POSTING_DATE, ENTRY_TS, ACCOUNT_NUMBER, ACCOUNT_LABEL, "
            "DEBIT_CREDIT, AMOUNT, USER_ID, LABEL, IS_MANUAL "
            f"FROM {SCHEMA}.JOURNAL_ENTRIES WHERE PIECE_ID = ? ORDER BY ENTRY_ID",
            (piece,),
        )
        motifs = alertes.loc[alertes["PIECE_ID"] == piece, ["TEST_CODE", "SEVERITE", "MOTIF"]].drop_duplicates()

        gauche, droite = st.columns([3, 2])
        with gauche:
            st.subheader("Lignes de la pièce")
            st.dataframe(lignes, hide_index=True)
            st.subheader("Tests déclenchés")
            st.dataframe(motifs, hide_index=True)

        with droite:
            st.subheader("Analyse Cortex")
            modele = st.selectbox("Modèle", MODELES_CORTEX)
            cle = f"cortex_{piece}"
            if st.button("Demander une analyse à Cortex"):
                with st.spinner("Cortex lit la pièce…"):
                    st.session_state[cle] = analyse_cortex(modele, piece, lignes, motifs)
            if cle in st.session_state:
                st.markdown(st.session_state[cle])
                st.caption("Note générée par un modèle : à vérifier, elle ne remplace pas le jugement de l'auditeur.")

            st.subheader("Revue de l'auditeur")
            with st.form(f"revue_{piece}", clear_on_submit=True):
                statut = st.radio("Conclusion", STATUTS, horizontal=True)
                commentaire = st.text_area("Commentaire")
                auteur = st.text_input("Revu par", value="Antoine")
                if st.form_submit_button("Enregistrer la revue"):
                    session.sql(
                        f"INSERT INTO {SCHEMA}.AUDIT_REVIEWS (PIECE_ID, STATUT, COMMENTAIRE, AUTEUR) "
                        "VALUES (?, ?, ?, ?)",
                        params=[piece, statut, commentaire, auteur],
                    ).collect()
                    st.success("Revue enregistrée.")

            historique = lire_frais(
                f"SELECT REVIEWED_AT, STATUT, AUTEUR, COMMENTAIRE FROM {SCHEMA}.AUDIT_REVIEWS "
                "WHERE PIECE_ID = ? ORDER BY REVIEWED_AT DESC",
                (piece,),
            )
            if not historique.empty:
                st.dataframe(historique, hide_index=True)
