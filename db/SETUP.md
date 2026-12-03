# Supabase project setup

Project `qprsavobltijpuhwqrhw`. Four things, all in the dashboard, none of them in code. The app
is finished and none of this is a code change — but sign-in cannot work until all four are done.

## 1. The schema

Run, in this order, in the SQL editor:

    db/schema.sql
    db/policies.sql
    db/supabase.sql

`db/check.sh` applies all three to a throwaway Postgres in Docker and asserts the result, including
a stubbed `auth.users` so the FK and the signup trigger are exercised. Run it before touching any
of them.

`supabase.sql` is the Supabase-only glue: it ties `public.users.id` to `auth.users.id` so
`auth.uid()` lines up with `current_user_id()` in every policy, and adds the trigger that creates a
profile row on signup. Without it every policy keyed on `auth.uid()` matches no row, so a signed-in
user sees an empty app — and the app's `refreshOrg()` queries tables that are not there.

## 2. The email template — this is what makes the code arrive

Authentication → Emails → **Magic Link**.

The stock template body is `{{ .ConfirmationURL }}` and nothing else, which is why an untouched
project sends a *link* and never a code, and why that link points at `http://localhost:3000` — the
default Site URL. There is no code in the email because the default template never asks for one.

`CloudClient.requestCode` calls `/auth/v1/otp` and `signIn` posts the six digits back to
`/auth/v1/verify`, so the template has to render the token:

    <h2>Your BisprBlow sign-in code</h2>
    <p style="font-size:28px;letter-spacing:4px"><strong>{{ .Token }}</strong></p>
    <p>It expires in an hour. If you didn't ask for it, ignore this.</p>

Both templates come off the same endpoint, so `{{ .Token }}` is the whole fix. Leave
`{{ .ConfirmationURL }}` out entirely: a desktop app has no website to land on, and a link that
opens localhost is worse than no link.

## 3. Google

- Google Cloud Console → OAuth client (Web application) → authorized redirect URI:
  `https://qprsavobltijpuhwqrhw.supabase.co/auth/v1/callback`
- Authentication → Providers → Google → paste the client ID and secret, enable.

Until this is on, `/auth/v1/settings` reports `"google": false` and `authorize` answers
`Unsupported provider: provider is not enabled`. `CloudClient.checkProviderEnabled` asks first and
surfaces that wording, rather than opening a browser onto a page of raw JSON.

## 4. Redirect allow-list

Authentication → URL Configuration → Redirect URLs → add:

    bisprblow://auth-callback

Miss this and Google itself succeeds while Supabase refuses the hand-back. The scheme is declared
in `Info.plist` under `CFBundleURLTypes` and read from `CloudConfig.callbackScheme`; change one and
you change all three. The bundle id (`com.bisprblow.app`) is separate from the scheme: the scheme
stays `bisprblow`, so this allow-list entry does not change with the id.

## Checking it from the outside

    BisprBlow --cloud-check

Reports which providers are on and whether each table exists, so §1 and §3 need no
curl and no asking. The tell for a missing table is `PGRST205`; a table that exists
but refuses the anon key answers `42501`, which is what a correctly-granted schema
does here — `policies.sql` grants to `authenticated` only. Nothing in it emails anyone.

§2 and §4 cannot be probed. **The allow-list especially looks checkable and is not:**
`/auth/v1/authorize?provider=google&redirect_to=...` answers 302 to Google for an
allowed callback *and* for a deliberately bogus one — measured, both. GoTrue validates
the redirect at the callback, after Google returns, so only a real sign-in exercises it.

    BisprBlow --sign-in <email>          # mails a real code to a real person
    BisprBlow --sign-in <email> <code>   # spends it, then prints session, org, leaderboard

That is the whole path — the same `CloudClient` methods the sheet calls. It is also the
only way to find out what §2 renders: a code means the template is `{{ .Token }}`, a bare
link means it is still stock (the link works too since `b1fe1cc`, it just is not the ask).
