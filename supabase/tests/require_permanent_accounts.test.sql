begin;

select plan(9);

insert into auth.users (
  id,
  aud,
  role,
  email,
  encrypted_password,
  email_confirmed_at,
  is_anonymous,
  raw_app_meta_data,
  raw_user_meta_data
)
values
  (
    '11111111-1111-4111-8111-111111111111',
    'authenticated',
    'authenticated',
    'owner@rls-test.invalid',
    '',
    now(),
    false,
    '{}',
    '{}'
  ),
  (
    '22222222-2222-4222-8222-222222222222',
    'authenticated',
    'authenticated',
    'other@rls-test.invalid',
    '',
    now(),
    false,
    '{}',
    '{}'
  ),
  (
    '33333333-3333-4333-8333-333333333333',
    'authenticated',
    'authenticated',
    'guest@rls-test.invalid',
    '',
    now(),
    true,
    '{}',
    '{}'
  );

insert into public.families (id, name, owner_id)
values (
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'Owner family',
  '11111111-1111-4111-8111-111111111111'
);

insert into public.family_members (id, family_id, user_id, role)
values (
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  '11111111-1111-4111-8111-111111111111',
  'owner'
);

insert into public.children (id, family_id, name)
values (
  'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'Owner child'
);

select ok(
  not has_table_privilege('anon', 'public.children', 'select'),
  'the anon role has no direct table read grant'
);

set local role anon;
select throws_ok(
  $$select * from public.children$$,
  '42501',
  null,
  'the unauthenticated anon role cannot read children'
);
reset role;

set local role authenticated;
select set_config(
  'request.jwt.claim.sub',
  '11111111-1111-4111-8111-111111111111',
  true
);
select set_config(
  'request.jwt.claims',
  '{"sub":"11111111-1111-4111-8111-111111111111","role":"authenticated","is_anonymous":false}',
  true
);
select is(
  (select count(*)::integer from public.children),
  1,
  'a permanent account can read its own family child'
);
select ok(
  (select private.is_permanent_user()),
  'a permanent account passes the permanent-user check'
);

select set_config(
  'request.jwt.claim.sub',
  '22222222-2222-4222-8222-222222222222',
  true
);
select set_config(
  'request.jwt.claims',
  '{"sub":"22222222-2222-4222-8222-222222222222","role":"authenticated","is_anonymous":false}',
  true
);
select is(
  (select count(*)::integer from public.children),
  0,
  'a different permanent account cannot read another family child'
);

select set_config(
  'request.jwt.claim.sub',
  '33333333-3333-4333-8333-333333333333',
  true
);
select set_config(
  'request.jwt.claims',
  '{"sub":"33333333-3333-4333-8333-333333333333","role":"authenticated","is_anonymous":true}',
  true
);
select ok(
  not (select private.is_permanent_user()),
  'an anonymous Auth user fails the permanent-user check'
);
select is(
  (select count(*)::integer from public.children),
  0,
  'an anonymous Auth user cannot read family data'
);
select throws_ok(
  $$insert into public.families (name, owner_id)
    values ('Guest family', '33333333-3333-4333-8333-333333333333')$$,
  '42501',
  null,
  'an anonymous Auth user cannot create a family'
);
select throws_ok(
  $$select public.accept_family_invite('ABCDEFGH')$$,
  '28000',
  null,
  'an anonymous Auth user cannot use the invite RPC'
);

select * from finish();
rollback;
