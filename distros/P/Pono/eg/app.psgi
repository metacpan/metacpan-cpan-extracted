use v5.36;
use utf8;
use Pono;

my $app = Pono->new;

$app->get('/' => sub ($c) {
    my $q = $c->req->query("q") || "nothing";
    $c->header("custom-header" => "foo");
    $c->text('Hello Pono!' . $q);
});

$app->get('/hello/:name' => sub ($c) {
    $c->json({ hello => $c->req->param('name') });
});

$app->to_app;
