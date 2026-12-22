# Nexus ERP

Tous les fichiers nécessaires au site sont à la racine du projet. `index.html` est la page d’accueil GitHub Pages.

## Configuration initiale de Supabase

1. **Sauvegardez d’abord les données dont vous pourriez avoir besoin.** L’exécution de `supabase-schema.sql` supprime les tables `erp_workspaces`, `erp_memberships`, `erp_invites` et `erp_member_invites`, ainsi que les données métier stockées dans ces tables. Les comptes d’authentification Supabase sont conservés.
2. Dans Supabase → **SQL Editor**, exécutez le contenu de `supabase-schema.sql`.
3. Dans Supabase Auth → **Sign In / Providers → Email**, activez provisoirement l’inscription et désactivez **Confirm email** pour ne pas envoyer de courriels. Après la création de l’entreprise, désactivez les nouvelles inscriptions publiques ; l’admin continuera à créer les membres depuis l’application.
4. Dans Supabase → **Edge Functions → Secrets**, définissez :
   - `ERP_INITIAL_ADMIN_EMAIL` : l’adresse de connexion individuelle choisie pour l’admin.
   - `ERP_INITIAL_ADMIN_SETUP_CODE` : un code aléatoire d’au moins 32 caractères. Gardez-le privé ; il sera saisi une seule fois lors de la création de l’entreprise.
5. Déployez une Edge Function nommée `manage-member` depuis Supabase → **Edge Functions** en copiant `supabase-manage-member.ts`. Laissez **Verify JWT** activé. La fonction utilise les clés secrètes Supabase côté serveur ; ne copiez jamais une clé secrète ou `service_role` dans le site.
6. Dans `supabase-config.js`, configurez l’URL du projet et sa clé publique anon/publishable. Cette clé peut être visible dans le navigateur ; la sécurité des données repose sur les règles RLS.
7. Publiez le site sur GitHub Pages. L’admin s’inscrit avec l’adresse configurée dans `ERP_INITIAL_ADMIN_EMAIL`, se connecte, puis saisit le nom de l’entreprise, son e-mail de contact et le code `ERP_INITIAL_ADMIN_SETUP_CODE`. Un seul espace d’entreprise peut être créé dans ce projet Supabase.
8. Dans **Administration → Gérer l’équipe**, l’admin crée les comptes individuels des membres. Le mot de passe temporaire est affiché une seule fois : transmettez-le par un canal sûr. Le membre se connecte puis peut le changer dans **Mon compte**. Aucun e-mail n’est envoyé.

Sans confirmation par e-mail, Supabase ne vérifie pas que la personne qui s’inscrit possède l’adresse saisie. Le code de configuration privé protège donc la création initiale de l’entreprise ; ne le partagez pas et ne l’ajoutez jamais au dépôt. Si l’adresse admin est déjà associée à un compte Auth inconnu, vérifiez et traitez ce compte dans Supabase Auth avant la configuration. L’accès à l’administration et la création des comptes membres restent réservés au rôle admin.

Les règles RLS et les fonctions SQL contrôlent l’accès côté base de données. Les données sont stockées ensemble dans un document JSON par entreprise ; les modifications simultanées depuis plusieurs appareils ne sont pas fusionnées automatiquement.

## GitHub Pages sans dossier supplémentaire

1. Dans le dépôt `https://github.com/thebee1/CRM`, remplacez dans `supabase-config.js` les valeurs d’exemple par l’URL Supabase et la clé publique anon/publishable.
2. Enregistrez sur `main`, puis attendez la mise à jour de GitHub Pages.
3. Dans Settings → Pages, choisissez **Deploy from a branch**, puis `main` et le dossier `/ (root)`.
4. `index.html`, `logo.jpeg` et `supabase-config.js` restent à la racine du projet.

`fiche.docx` est exclu par `.gitignore` pour éviter sa publication accidentelle. Ne l’ajoutez pas manuellement au dépôt.

## Téléphone

L’interface s’adapte aux écrans mobiles et la barre des modules défile horizontalement.
