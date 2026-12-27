use v5.40;
use File::Spec ();
use Xeno::Recipe;
#
name 'fmt';
kind 'library';
description 'A modern formatting library';
homepage 'https://fmt.dev';
license 'MIT';
#
add_configs 'header_only' => ( type => 'bool', default => false, desc => 'Install headers only without compiling' );
add_configs 'shared'      => ( type => 'bool', default => true,  desc => 'Build shared library' );
#
add_version '11.0.2' => sub ($ctx) {
    return {
        url              => 'https://github.com/fmtlib/fmt/releases/download/11.0.2/fmt-11.0.2.zip',
        sha256           => '40fc58bebcf38c759e11a7bd8fdc163507d2423ef5058bba7f26280c5b9c5465',
        strip_components => 1,
        driver           => ( $ctx->option('header_only') ? 'header_only' : 'cmake' ),
        cmake_args       => [ '-DFMT_DOC=OFF', '-DFMT_TEST=OFF' ]
    };
};
#
add_tool_deps 'cmake@>=3.15', when => '-header_only';
#
on_test sub ($ctx) {
    my $hdr = File::Spec->catfile( $ctx->stage_dir, 'include', 'fmt', 'core.h' );
    die "Missing fmt/core.h at '$hdr'\n" unless -f $hdr;
};
