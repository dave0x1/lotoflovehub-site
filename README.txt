SETUP
1. Create a free project at supabase.com.
2. SQL Editor: paste all of setup.sql and click Run (safe to run again later).
3. Authentication > Users > Add user (your email, a strong password, auto-confirm).
4. Authentication settings: turn OFF new user sign-ups.
5. SQL Editor, using your email:
   insert into public.hosts select id from auth.users where email = 'you@example.com';
   Then check it worked (should return 1 row):
   select * from public.hosts;
   If it returns 0 rows, the email did not match the user from step 3.
6. Copy the project URL and public key into config.js.
7. Upload index.html, host.html, config.js and hero.png together to your host (e.g. Netlify).
8. Open yoursite/host.html, log in, create a code, then claim it on another phone.

DATA AND SECURITY
- Claimed codes store the recipient's bank name, account number and account
  name in plain text. Every host can see them, so only add trusted people to
  public.hosts. Delete codes you no longer need from the host dashboard; that
  erases the claim details and stops the link from working.
- Use a strong, unique password for the host account in a password manager.
  This page does not handle a second factor, so do not rely on MFA.
- Each code works once. Checking a code is limited to 30 attempts and claiming
  to 10 attempts per IP every 15 minutes.
- Test with fake account details first. Pay from your bank app, confirm the
  account name matches, then tap Mark paid. Have a developer review it before
  real use.
