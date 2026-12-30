#!/usr/bin/env perl
# maint/crd-drift-check.pl: a GVK that ignore_missing_kinds records as
# deliberately not shipped (cilium.io/v2alpha1/CiliumNodeConfig, a deprecated
# extra version with the schema of the modelled v2) must not be rendered by
# --render/--check -- otherwise --check reports a MISSING IN LIB for a class
# nobody is meant to add. The script runs its main body on load, so the two
# subs are lifted out of the source text and evaluated on their own, as
# t/99 does.
use strict;
use warnings;
use Test::More;
use FindBin;

my $source = do {
    open my $fh, '<:raw', "$FindBin::Bin/../maint/crd-drift-check.pl" or die $!;
    local $/;
    <$fh>;
};
my ($render_for) = $source =~ /^(sub render_for \{.*?^\})$/ms;
my ($excepted)   = $source =~ /^(sub gvk_excepted \{.*?^\})$/ms;
ok($render_for && $excepted, 'found render_for and gvk_excepted in the script')
    or BAIL_OUT('maint/crd-drift-check.pl no longer defines them');

{
    package T165;
    use strict;
    use warnings;
    our @rendered;
    sub load_overlay { return { kinds => {} } }
    sub render_gvk { my ($o, $p, $u) = @_; push @rendered, "$u->{version}/$u->{kind}"; return {} }
    sub _merge_rendered_files { return }
    ## no critic
    eval "$render_for\n$excepted\n1;" or die $@;
}

my $upstream = {
    'cilium.io/v2/CiliumNodeConfig'       => { kind => 'CiliumNodeConfig', version => 'v2' },
    'cilium.io/v2alpha1/CiliumNodeConfig' => { kind => 'CiliumNodeConfig', version => 'v2alpha1' },
};
my $exceptions = { ignore_missing_kinds => [
    { provider => 'Cilium', gvk => 'cilium.io/v2alpha1/CiliumNodeConfig', reason => 'x' },
] };

@T165::rendered = ();
T165::render_for({}, 'Cilium', $upstream, $exceptions);
is_deeply([ sort @T165::rendered ], ['v2/CiliumNodeConfig'], 'the excepted GVK is not rendered');

@T165::rendered = ();
T165::render_for({}, 'Traefik', $upstream, $exceptions);
is(scalar @T165::rendered, 2, 'an exception for another provider does not apply');

done_testing;
