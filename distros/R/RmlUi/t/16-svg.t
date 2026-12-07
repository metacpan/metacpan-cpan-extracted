use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use File::Copy qw(copy);
use RmlUi;

# Observe the real rasterized RGBA data and the draw which uses it.
# No display, font or OpenGL driver is required for this part.
{
    package Local::SVGRenderer;
    sub new { bless { textures => {}, drawn => {}, geometry => {}, loaded => 0 }, shift }
    sub compile_geometry { $_[0]{geometry}{$_[1]} = 1; 1 }
    sub release_geometry { delete $_[0]{geometry}{$_[1]} }
    sub render_geometry {
        my ($self, $geometry, $x, $y, $texture) = @_;
        $self->{drawn}{$texture} = 1 if $texture;
    }
    sub load_texture { ++$_[0]{loaded}; undef }
    sub generate_texture {
        my ($self, $id, $bytes, $w, $h) = @_;
        die "invalid SVG texture" unless $w > 0 && $h > 0 && length($bytes) == $w * $h * 4;
        $self->{textures}{$id} = [$bytes, $w, $h];
        return 1;
    }
    sub release_texture { delete $_[0]{textures}{$_[1]} }
    sub enable_scissor_region {}
    sub set_scissor_region {}
    sub set_transform {}
}

my $dir = tempdir(CLEANUP => 1);
sub write_file {
    my ($name, $data) = @_;
    my $path = File::Spec->catfile($dir, $name);
    open my $fh, '>:raw', $path or die "open $path: $!";
    print {$fh} $data or die "write $path: $!";
    close $fh or die "close $path: $!";
    return $path;
}
write_file('fixture.svg', '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32" fill="red"/></svg>');
my $style = 'display: block; width: 32px; height: 32px;';
my @modes = (
    ['file', qq{<svg src="fixture.svg" style="$style"/>}],
    ['inline', qq{<svg width="32" height="32" viewBox="0 0 32 32" style="$style"><rect width="32" height="32" fill="red"/></svg>}],
    ['decorator', qq{<div style="$style decorator: svg(fixture.svg crop-to-content);"/>}],
);
sub document_file {
    my ($name, $markup) = @_;
    return write_file("$name.rml",
        '<rml><head><style>body { width: 128px; height: 128px; }</style></head><body>' .
        $markup . '</body></rml>');
}
sub draw_document {
    my ($ctx, $path) = @_;
    my $doc = $ctx->load_document($path) or die "cannot load $path";
    $doc->show;
    ok($ctx->update, 'update SVG document');
    ok($ctx->render, 'render SVG document');
    return $doc;
}
for my $mode (@modes) {
    subtest $mode->[0] => sub {
        my $backend = Local::SVGRenderer->new;
        ok(RmlUi::initialize(renderer => $backend), 'custom renderer initialized');
        my $ctx = RmlUi::create_context('svg', 128, 128);
        my $doc = draw_document($ctx, document_file(@$mode));
        my @red = grep {
            my ($bytes, $w, $h) = @{$backend->{textures}{$_}};
            my $center = (int($h / 2) * $w + int($w / 2)) * 4;
            substr($bytes, $center, 4) eq pack('C4', 255, 0, 0, 255)
                && $backend->{drawn}{$_}
        } keys %{$backend->{textures}};
        ok(@red, 'opaque red SVG pixels generated and drawn');
        is($backend->{loaded}, 0, 'SVG bypasses ordinary image decoder');
        RmlUi::shutdown();
        is(scalar keys %{$backend->{textures}}, 0, 'SVG textures released');
        is(scalar keys %{$backend->{geometry}}, 0, 'SVG geometry released');
        done_testing;
    };
}

SKIP: {
    my ($icon) = grep { -f $_ } (
        glob('/usr/share/icons/*/scalable/places/folder.svg'),
        glob('/usr/share/icons/*/scalable/places/folder-symbolic.svg'),
    );
    skip 'no installed Linux SVG folder icon', 1 unless $^O eq 'linux' && $icon;
    subtest 'installed desktop icon' => sub {
        copy($icon, File::Spec->catfile($dir, 'theme.svg')) or die "copy $icon: $!";
        my $backend = Local::SVGRenderer->new;
        ok(RmlUi::initialize(renderer => $backend), 'custom renderer initialized');
        my $ctx = RmlUi::create_context('theme', 128, 128);
        my $doc = draw_document($ctx, document_file('theme', qq{<svg src="theme.svg" style="$style"/>}));
        my @visible = grep {
            my ($bytes) = @{$backend->{textures}{$_}};
            $backend->{drawn}{$_} && grep { $_ > 0 } unpack('x3C' x (length($bytes) / 4), $bytes)
        } keys %{$backend->{textures}};
        ok(@visible, 'installed SVG icon produces visible pixels and is drawn');
        RmlUi::shutdown();
        done_testing;
    };
}

SKIP: {
    skip 'set RMLUI_TEST_WINDOW=1 for native SVG rendering', 1 unless $ENV{RMLUI_TEST_WINDOW};
    subtest 'native SDL/OpenGL' => sub {
        my $ctx = RmlUi::open_window(title => 'SVG regression', width => 320, height => 240);
        for my $mode (@modes) {
            my $doc = draw_document($ctx, document_file(@$mode));
            $doc->close;
            $ctx->update;
        }
        RmlUi::shutdown();
        ok(!$ctx->is_valid, 'native SVG window shut down');
        done_testing;
    };
}
done_testing;
