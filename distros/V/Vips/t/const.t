use strict;
use warnings;
use Test::More;

use Vips::Image;
use Vips::Const qw(:all);

# export tag => [GType, constant prefix]
my %GROUP = (
    direction            => ['VipsDirection',           'VIPS_DIRECTION_'],
    format               => ['VipsBandFormat',          'VIPS_FORMAT_'],
    interpretation       => ['VipsInterpretation',      'VIPS_INTERPRETATION_'],
    coding               => ['VipsCoding',              'VIPS_CODING_'],
    kernel               => ['VipsKernel',              'VIPS_KERNEL_'],
    angle                => ['VipsAngle',               'VIPS_ANGLE_'],
    angle45              => ['VipsAngle45',             'VIPS_ANGLE45_'],
    extend               => ['VipsExtend',              'VIPS_EXTEND_'],
    align                => ['VipsAlign',               'VIPS_ALIGN_'],
    compass_direction    => ['VipsCompassDirection',    'VIPS_COMPASS_DIRECTION_'],
    interesting          => ['VipsInteresting',         'VIPS_INTERESTING_'],
    size                 => ['VipsSize',                'VIPS_SIZE_'],
    operation_math       => ['VipsOperationMath',       'VIPS_OPERATION_MATH_'],
    operation_math2      => ['VipsOperationMath2',      'VIPS_OPERATION_MATH2_'],
    operation_round      => ['VipsOperationRound',      'VIPS_OPERATION_ROUND_'],
    operation_relational => ['VipsOperationRelational', 'VIPS_OPERATION_RELATIONAL_'],
    operation_boolean    => ['VipsOperationBoolean',    'VIPS_OPERATION_BOOLEAN_'],
    operation_complex    => ['VipsOperationComplex',    'VIPS_OPERATION_COMPLEX_'],
    operation_complexget => ['VipsOperationComplexget', 'VIPS_OPERATION_COMPLEXGET_'],
    operation_morphology => ['VipsOperationMorphology', 'VIPS_OPERATION_MORPHOLOGY_'],
    blend_mode           => ['VipsBlendMode',           'VIPS_BLEND_MODE_'],
    precision            => ['VipsPrecision',           'VIPS_PRECISION_'],
    access               => ['VipsAccess',              'VIPS_ACCESS_'],
    fail_on              => ['VipsFailOn',              'VIPS_FAIL_ON_'],
    foreign_keep         => ['VipsForeignKeep',         'VIPS_FOREIGN_KEEP_'],
    foreign_dz_container => ['VipsForeignDzContainer',  'VIPS_FOREIGN_DZ_CONTAINER_'],
);

is_deeply([ sort grep { $_ ne 'all' } keys %Vips::Const::EXPORT_TAGS ], [ sort keys %GROUP ],
    'every export tag is checked');
is_deeply(\%Vips::Const::ENUM_TYPES, { map { $GROUP{$_}[0] => $_ } keys %GROUP },
    '%ENUM_TYPES maps every GType to its tag');

for my $tag (sort keys %GROUP) {
    my ($type, $prefix) = @{ $GROUP{$tag} };

    subtest $tag => sub {
        # Const.pm is generated from the libvips used to prepare the release.
        # An older libvips may lack whole enums or some values, a newer one
        # may have more: compare what both know.
        my %values = eval { Vips::Operation::_enum_values($type) };
        plan skip_all => "$type is not in this libvips (" . Vips::version_string() . ")"
            unless %values;

        my %have;
        for my $name (@{ $Vips::Const::EXPORT_TAGS{$tag} }) {
            like($name, qr/^\Q$prefix\E/, "$name has prefix $prefix");
            (my $nick = lc substr($name, length $prefix)) =~ tr/_/-/;
            $have{$nick} = 1;
            next unless exists $values{$nick};    # value newer than this libvips
            is(Vips::Const->can($name)->(), $values{$nick}, "$name == libvips $type '$nick'");
        }

        # Release check: tools/gen-const.pl must be rerun when libvips has
        # new values. Not a failure for users of a newer libvips.
        if ($ENV{RELEASE_TESTING}) {
            my @missing = grep { !$have{$_} && !/^(last|error|notset)$/ } sort keys %values;
            is_deeply(\@missing, [], "all $type values have constants (rerun tools/gen-const.pl)");
        }
    };
}

subtest 'export' => sub {
    plan tests => 3;
    is(VIPS_FORMAT_UCHAR, 0, ':all exports VIPS_FORMAT_UCHAR');
    is(Vips::Const::VIPS_DIRECTION_HORIZONTAL, 0, 'fully qualified name works');

    package Some::Other;
    Vips::Const->import(':kernel');
    main::ok(defined &Some::Other::VIPS_KERNEL_LANCZOS3, 'tag import');
};

done_testing();
