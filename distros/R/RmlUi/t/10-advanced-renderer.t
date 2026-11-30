use strict;
use warnings;
use Test::More;
use RmlUi;

{
    package Local::Advanced;
    sub new { bless { geom => {}, filters => {}, shaders => {}, layers => [],
        compiled_filters => [], compiled_shaders => [], composites => [],
        shader_draws => 0, pushes => 0, pops => 0, clips => 0 }, shift }
    sub compile_geometry { $_[0]{geom}{$_[1]} = 1; 1 }
    sub render_geometry {
        die "layer draw failure\n" if $_[0]{fail_draw} && @{$_[0]{layers}};
    }
    sub release_geometry { delete $_[0]{geom}{$_[1]} }
    sub load_texture { undef }
    sub generate_texture { 0 }
    sub release_texture {}
    sub enable_scissor_region {}
    sub set_scissor_region {}
    sub set_transform {}
    sub enable_clip_mask {}
    sub render_to_clip_mask { ++$_[0]{clips} }
    sub push_layer {
        my ($self, $id) = @_;
        push @{$self->{layers}}, $id;
        ++$self->{pushes};
        return 1;
    }
    sub composite_layers {
        my ($self, $source, $destination, $blend, $filters) = @_;
        push @{$self->{composites}}, [$source, $destination, $blend, $filters];
    }
    sub pop_layer {
        my ($self, $id) = @_;
        die "unbalanced layer" unless pop(@{$self->{layers}}) == $id;
        ++$self->{pops};
    }
    sub compile_filter {
        my ($self, $id, $name, $parameters) = @_;
        $self->{filters}{$id} = 1;
        push @{$self->{compiled_filters}}, [$name, $parameters];
        return 1;
    }
    sub release_filter { delete $_[0]{filters}{$_[1]} }
    sub compile_shader {
        my ($self, $id, $name, $parameters) = @_;
        $self->{shaders}{$id} = 1;
        push @{$self->{compiled_shaders}}, [$name, $parameters];
        return 1;
    }
    sub render_shader { ++$_[0]{shader_draws} }
    sub release_shader { delete $_[0]{shaders}{$_[1]} }
}

{
    package Local::Partial;
    our @ISA = ('Local::Advanced');
    sub can {
        return undef if $_[1] eq 'pop_layer';
        return UNIVERSAL::can($_[0], $_[1]);
    }
}
ok(!eval { RmlUi::initialize(renderer => Local::Partial->new); 1 }, 'incomplete group rejected');
my $backend = Local::Advanced->new;
ok(RmlUi::initialize(renderer => $backend), 'advanced renderer initialized');
my $ctx = RmlUi::create_context('advanced', 320, 240);
my $doc = $ctx->load_document_from_string(q{
<rml><head><style>
body { display: block; width: 320px; height: 240px; }
#filtered { display: block; width: 100px; height: 60px;
 background-color: red; filter: blur(2px); }
#gradient { display: block; width: 100px; height: 60px;
 decorator: linear-gradient(90deg, red, blue); }
#clip { display: block; width: 50px; height: 30px;
 border-radius: 8px; overflow: hidden; }
#inside { display: block; width: 80px; height: 50px;
 background-color: green; }
</style></head><body>
<div id="filtered"/><div id="gradient"/>
<div id="clip"><div id="inside"/></div>
</body></rml>
});
$doc->show;
ok($ctx->update, 'update');
ok($ctx->render, 'render');
my ($blur) = grep { $_->[0] eq 'blur' } @{$backend->{compiled_filters}};
ok($blur, 'native blur compiled');
is($blur && $blur->[1]{sigma}, 2, 'numeric filter parameter');
my ($gradient) = grep { $_->[0] eq 'linear-gradient' } @{$backend->{compiled_shaders}};
ok($gradient, 'native gradient compiled');
is(ref($gradient && $gradient->[1]{p0}), 'ARRAY', 'vector parameter copied');
my $stops = $gradient && $gradient->[1]{color_stop_list};
is(ref($stops), 'ARRAY', 'gradient stop list copied');
is(scalar(@{$stops || []}), 2, 'two gradient stops');
is_deeply($stops && $stops->[0]{color}, [255,0,0,255], 'first stop RGBA');
ok($backend->{shader_draws}, 'shader drawn');
ok($backend->{pushes}, 'filter pushed layer');
ok(@{$backend->{composites}}, 'layers composited');
ok($backend->{clips}, 'rounded overflow generated clip geometry');
is($backend->{pushes}, $backend->{pops}, 'layer pushes balanced');
is(scalar @{$backend->{layers}}, 0, 'base layer restored');
$backend->{fail_draw} = 1;
ok(!eval { $ctx->render; 1 }, 'draw exception propagated');
is($@, "layer draw failure\n", 'draw exception preserved');
is($backend->{pushes}, $backend->{pops}, 'pops still run after exception');
is(scalar @{$backend->{layers}}, 0, 'base layer restored after exception');
$backend->{fail_draw} = 0;
ok($ctx->render, 'render after exception');
RmlUi::shutdown();
is(scalar keys %{$backend->{geom}}, 0, 'geometry released');
is(scalar keys %{$backend->{filters}}, 0, 'filters released');
is(scalar keys %{$backend->{shaders}}, 0, 'shaders released');
is_deeply($stops && $stops->[0]{color}, [255,0,0,255], 'copied stops survive shutdown');
done_testing;
