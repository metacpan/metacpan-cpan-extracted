use v5.40;
use File::Spec ();
use Xeno::Recipe;
#
name 'zlib';
github 'madler/zlib';
kind 'library';
description 'A Massively Spiffy Yet Delicately Unobtrusive Compression Library';
homepage 'https://zlib.net/';
license 'Zlib';
driver 'cmake';
#
add_extsources 'pacman::zlib',    when => sub ($ctx) { $ctx->is_mingw };
add_extsources 'apt::zlib1g-dev', 'pacman::zlib', when => sub ($ctx) { $ctx->is_linux };
add_extsources 'brew::zlib',      when => sub ($ctx) { $ctx->is_darwin };
#
add_configs 'shared' => ( type => 'bool', default => true, desc => 'Build shared library' );
#
add_urls(
    archive =>
        [ 'https://github.com/madler/zlib/releases/download/v$(version)/zlib-$(version).tar.gz', 'https://zlib.net/fossils/zlib-$(version).tar.gz' ],
    github => 'https://github.com/madler/zlib.git'
);
#
add_version 'archive:1.3.1' => '9a93b2b7dfdac77ceba5a558a580e74667dd6fede4585b91eefb60f03b72df23';
add_version 'github:1.3.1'  => 'v1.3.1';
#
add_tool_deps 'cmake@>=3.16';
#
on_load sub ($ctx) {
    if ( $ctx->is_plat('windows') ) {
        $ctx->add_tool('ninja');
        $ctx->set_policy( 'package.cmake_generator.ninja', true );
    }
};
#
on_install sub ($ctx) {
    my @configs = ('-DZLIB_BUILD_EXAMPLES=OFF');
    $ctx->cmake_install( \@configs );
};
#
on_test sub ($ctx) {
    my $hdr = File::Spec->catfile( $ctx->stage_dir, 'include', 'zlib.h' );
    die "Missing zlib.h at '$hdr'\n" unless -f $hdr;
    $ctx->check_csnippets(
        test => <<'C'
#include <zlib.h>
int main(void) {
    const char *ver = zlibVersion();
    return (ver && ver[0] == '1') ? 0 : 1;
}
C
    );
};
