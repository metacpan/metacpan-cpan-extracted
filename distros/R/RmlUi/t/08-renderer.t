use strict;
use warnings;
use Test::More;
use Scalar::Util qw(weaken);
use RmlUi;

{
    package Local::Renderer;
    sub new { bless { geometry => {}, textures => {}, draws => [], releases => 0 }, shift }
    sub compile_geometry {
        my ($self, $id, $vertices, $indices) = @_;
        $self->{geometry}{$id} = [$vertices, $indices];
        $self->{sample} = [$vertices, $indices];
        return 1;
    }
    sub render_geometry {
        my ($self, @args) = @_;
        die "draw failure\n" if $self->{fail_draw};
        $self->{reenter}->() if $self->{reenter};
        push @{$self->{draws}}, \@args;
    }
    sub release_geometry {
        my ($self, $id) = @_;
        delete $self->{geometry}{$id};
        ++$self->{releases};
        die "release failure\n" if $self->{fail_release};
    }
    sub load_texture {
        my ($self, $id, $source) = @_;
        $self->{textures}{$id} = $source;
        $self->{loaded}++;
        return [2, 2];
    }
    sub generate_texture {
        my ($self, $id, $bytes, $w, $h) = @_;
        die 'bad RGBA length' unless length($bytes) == $w * $h * 4;
        $self->{textures}{$id} = $bytes;
        $self->{generated}++;
        return 1;
    }
    sub release_texture { delete $_[0]{textures}{$_[1]} }
    sub enable_scissor_region { $_[0]{scissor} = $_[1] }
    sub set_scissor_region { $_[0]{rect} = [@_[1..4]] }
    sub set_transform { $_[0]{transform} = $_[1] }
}

ok(!eval { RmlUi::initialize(renderer => bless({}, 'Local::Incomplete')); 1 },
    'missing methods rejected');
my $backend = Local::Renderer->new;
my $weak = $backend;
weaken($weak);
ok(RmlUi::initialize(renderer => $backend), 'custom renderer');
ok(RmlUi::initialize(), 'idempotent initialize');
ok(!eval { RmlUi::initialize(renderer => $backend); 1 }, 'cannot replace live renderer');
my $ctx = RmlUi::create_context('render', 320, 240);
my $doc = $ctx->load_document_from_string(q{
<rml><head><style>
body { display: block; width: 320px; height: 240px; }
#box { display: block; width: 40px; height: 30px; background-color: red; }
</style></head><body><div id="box"/><img src="test.png"/></body></rml>
});
$doc->show;
$ctx->update;
ok($ctx->render, 'render through Perl');
ok(@{$backend->{draws}}, 'draw callback invoked');
ok(keys %{$backend->{geometry}}, 'compiled geometry retained');
my ($vertices, $indices) = @{$backend->{sample}};
is(scalar @{$vertices->[0]}, 8, 'vertex shape');
ok(@$indices && @$indices % 3 == 0, 'triangle indices');
ok($backend->{loaded}, 'image texture callback invoked');
ok(grep($_->[3] == 0, @{$backend->{draws}}), 'untextured background actually drawn');
ok(grep($_->[3] != 0, @{$backend->{draws}}), 'textured image actually drawn');

$backend->{fail_draw} = 1;
ok(!eval { $ctx->render; 1 }, 'renderer exception rethrown');
is($@, "draw failure\n", 'exception preserved');
$backend->{fail_draw} = 0;
$backend->{reenter} = sub { $ctx->update };
ok(!eval { $ctx->render; 1 }, 'renderer reentry rejected');
like($@, qr/renderer callback|event callback/, 'reentry error');
delete $backend->{reenter};
ok($ctx->render, 'renderer remains usable');
$doc->close;
$ctx->update;
$ctx->close;
RmlUi::shutdown();
is(scalar keys %{$backend->{geometry}}, 0, 'all geometry released');
is(scalar keys %{$backend->{textures}}, 0, 'all textures released');
ok($backend->{releases}, 'release callbacks executed');
ok(@$vertices, 'copied vertex data survives release');
undef $backend;
ok(!defined $weak, 'backend reference released');

my $bad = Local::Renderer->new;
RmlUi::initialize(renderer => $bad);
my $c = RmlUi::create_context('release', 100, 100);
# Use the same explicit layout as the successful rendering case above.
# A shutdown exception test is meaningful only if native geometry exists.
my $d = $c->load_document_from_string(q{
<rml><head><style>
body { display: block; width: 100px; height: 100px; }
#box { display: block; width: 40px; height: 30px; background-color: red; }
</style></head><body><div id="box"/></body></rml>
});
$d->show;
ok($c->update, 'shutdown fixture update');
my $box = $d->get_element_by_id('box');
my ($x, $y, $w, $h) = $box->bounding_box;
is_deeply([$w, $h], [40, 30], 'shutdown fixture has a nonzero block box');
ok($c->render, 'shutdown fixture render');
ok(keys %{$bad->{geometry}}, 'shutdown fixture has live compiled geometry');
my $released_before = $bad->{releases};
$bad->{fail_release} = 1;
ok(!eval { RmlUi::shutdown(); 1 }, 'shutdown release exception rethrown');
is($@, "release failure\n", 'shutdown error preserved');
ok(!RmlUi::is_initialized(), 'shutdown completed despite error');
ok($bad->{releases} > $released_before, 'shutdown actually called release_geometry');
is(scalar keys %{$bad->{geometry}}, 0, 'release completed');
ok(RmlUi::initialize(), 'headless reinitialization');
RmlUi::shutdown();
done_testing;
