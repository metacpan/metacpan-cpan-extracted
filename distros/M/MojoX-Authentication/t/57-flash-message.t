use v5.24;
use warnings;
use Test::More;
use FindBin qw< $Bin >;
use lib "$Bin/lib";

for my $module (qw< Test::Mojo Mojolicious::Plugin::Authentication >) {
   eval "require $module; 1" or plan skip_all => "$module not available";
}
eval { require Net::SAML2; Net::SAML2->VERSION(0.86); 1 }
   or plan skip_all => 'Net::SAML2 0.86 not available';

use Mojolicious::Lite;
use experimental qw< signatures >;   # after Mojolicious::Lite, which re-enables its warning
use MojoX::Authentication;
require TestSAML2;

# Every controller outcome leaves a flash message { class, key, args }:
# the application maps key to its own (translated) text and fills it in
# sprintf-like with args, so no text is fixed by the library.

my $saml2 = TestSAML2->new;
my $mauth = MojoX::Authentication->new(
   model => {
      providers => [
         {
            class => 'MojoX::Authentication::Model::Hash',
            args  => { db => { foo => { secret => 'right' } },
                       secrets_are_cleartext => 1,
                       # Argon2 at its minimum, slow testers time out
                       # otherwise: see t/36
                       crypt_passphrase => { encoder => { module => q<Argon2>,
                          memory_cost => q<8k>, time_cost => 1 } } },
         },
         $saml2,
      ],
   },
);
$mauth->app_startup(app);
app->log->level('fatal');

my $show = sub ($c) { $c->render(json => $c->flash('message')) };
get  '/public'    => $show => 'public_root';
get  '/protected' => $show => 'protected_root';
get  '/token'     => sub ($c) { $c->render(text => $c->csrf_token) };
post '/login'     => sub ($c) { $mauth->ctr_credentials_login($c) };
get  '/saml2'     => sub ($c) { $mauth->ctr_saml2_login($c, {}) };
post '/sso'       => sub ($c) { $mauth->ctr_saml2_sso_post($c) };

my $t = Test::Mojo->new;

sub message_after ($location) {
   $t->status_is(302)->header_like(Location => qr{/\Q$location\E\z});
   return $t->get_ok("/$location")->tx->res->json;
}

my $token = $t->get_ok('/token')->tx->res->text;

$t->post_ok('/login',
   form => { username => 'foo', password => 'wrong', csrf_token => $token });
is_deeply message_after('public'),
   { class => 'error', key => 'mojox-authentication-auth-error', args => [] },
   'credentials, refused';

$t->post_ok('/login',
   form => { username => 'foo', password => 'right', csrf_token => $token });
is_deeply message_after('protected'),
   { class => 'info', key => 'mojox-authentication-welcome', args => ['foo'] },
   'credentials, welcome';

$t->get_ok('/saml2?provider=nope');
is_deeply message_after('public'),
   { class => 'error', key => 'mojox-authentication-generic-error',
     args => [] },
   'SAML2 login cannot start';

$t->reset_session;
$t->post_ok('/sso', form => { SAMLResponse => 'whatever' });
is_deeply message_after('public'),
   { class => 'error', key => 'mojox-authentication-auth-error', args => [] },
   'SAML2, refused';

$saml2->next_user({ key => 'bob@example.com' });
$t->get_ok('/saml2')->status_is(302);
$t->post_ok('/sso', form => { SAMLResponse => 'whatever' });
is_deeply message_after('protected'),
   { class => 'info', key => 'mojox-authentication-welcome',
     args => ['bob@example.com'] },
   'SAML2, welcome';

done_testing();
