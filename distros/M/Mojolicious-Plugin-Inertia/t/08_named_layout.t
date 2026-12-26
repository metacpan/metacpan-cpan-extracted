use Test::More;
use Test::Mojo;
use Mojolicious::Lite;
use lib 'lib';

plugin 'Inertia' => { version => 'v1', layout => 'layouts/inertia.html.ep' };
get '/' => sub { shift->inertia('Home', {}) };

my $t = Test::Mojo->new;
$t->get_ok('/')
  ->status_is(200)
  ->element_exists('#app[data-page]')
  ->content_like(qr/&quot;component&quot;:&quot;Home&quot;/);

done_testing();

__DATA__
@@ layouts/inertia.html.ep
<div id="app" data-page="<%= $data_page %>"></div>
