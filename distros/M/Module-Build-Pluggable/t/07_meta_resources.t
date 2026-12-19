use strict;
use warnings;
use utf8;
use Test::More;
use File::Spec;
use lib File::Spec->rel2abs('lib');
use Test::Module::Build::Pluggable;

subtest 'Module::Build::Pluggable::Base#add_meta_resources' => sub {
    my $test = Test::Module::Build::Pluggable->new();

    $test->write_plugin('Module::Build::Pluggable::Resources', <<'...');
package Module::Build::Pluggable::Resources;
use strict;
use warnings;
use utf8;
use parent qw/Module::Build::Pluggable::Base/;

sub HOOK_configure {
    my $self = shift;
    $self->add_meta_resources(
        repository => 'git://example.com/plugin.git',
        homepage   => 'http://example.com/plugin',
    );
}

1;
...

    $test->write_file('Build.PL', <<'...');
use strict;
use Module::Build::Pluggable (
    'Resources',
);

my $builder = Module::Build::Pluggable->new(
    dist_name => 'Eg',
    dist_version => 0.01,
    dist_abstract => 'test',
    dynamic_config => 0,
    module_name => 'Eg',
    requires => {},
    provides => {},
    author => 1,
    dist_author => 'test',
    meta_merge => {
        resources => {
            bugtracker => 'http://example.com/bugs',
            homepage   => 'http://example.com/buildpl',
        },
    },
);
$builder->create_build_script();
...

    $test->write_file('MANIFEST', join("\n", qw(MANIFEST)));

    $test->run_build_pl();
    my $meta = $test->read_file('MYMETA.yml');
    like($meta, qr{bugtracker: http://example\.com/bugs}, 'keeps bugtracker from Build.PL');
    like($meta, qr{homepage: http://example\.com/buildpl}, 'Build.PL wins over the plugin');
    like($meta, qr{repository: git://example\.com/plugin\.git}, 'adds repository from the plugin');
    note $meta;
};

done_testing;
