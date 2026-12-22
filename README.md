# Nexus ERP

Tous les fichiers nécessaires au site sont à la racine du projet. `index.html` est la page d’accueil GitHub Pages.

## Supabase

1. Créez un projet Supabase et exécutez `supabase-schema.sql` dans l’éditeur SQL.
2. Dans `supabase-config.js`, remplacez les valeurs d’exemple par l’URL du projet et sa clé publique anon/publishable. N’utilisez jamais de clé `service_role`.
3. Dans Supabase Auth, activez l’inscription par e-mail/mot de passe et autorisez l’URL GitHub Pages comme site et URL de redirection.
4. Le premier utilisateur crée l’espace de son entreprise. Les collègues s’inscrivent et le rejoignent avec un code à usage unique, valable 7 jours. Le responsable génère le code dans Administration et le partage avec eux.

Les règles RLS limitent l’accès aux membres de l’entreprise. Les données sont stockées ensemble dans un document JSON par entreprise ; les modifications simultanées depuis plusieurs appareils ne sont pas fusionnées automatiquement.

## GitHub Pages sans dossier supplémentaire

1. Créez un dépôt GitHub et ajoutez les fichiers de la racine, en laissant `fiche.docx` de côté.
2. Dans Settings → Pages, choisissez **Deploy from a branch**, puis `main` et le dossier `/ (root)`.
3. Après publication, ouvrez l’adresse Pages du dépôt. Le site utilise `index.html` et charge `logo.jpeg` et `supabase-config.js` depuis le même dossier.

`fiche.docx` est exclu par `.gitignore` pour éviter sa publication accidentelle. Ne l’ajoutez pas manuellement au dépôt.

## Téléphone

L’interface s’adapte aux écrans mobiles et la barre des modules défile horizontalement.
