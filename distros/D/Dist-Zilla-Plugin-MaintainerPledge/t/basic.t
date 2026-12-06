use Test2::V0;
use Test::DZil;

my $dist_ini = dist_ini(
    {   name             => 'DZT-Sample',
        abstract         => 'Sample DZ Dist',
        author           => 'E. Xavier Ample <example@example.org>',
        license          => 'Perl_5',
        copyright_holder => 'E. Xavier Ample',
        version          => '1.0.0',
    },
    qw/
      GatherDir
      FakeRelease
      /,
    [   'MaintainerPledge' => {
            pledge_file => 'FOO',
            maintainer  => 'E. Xavier Ample <example@example.org>'
        }
    ],
);
my $test_zilla = Builder->from_config(
    { dist_root => 'corpus' },
    {   add_files => { 'source/dist.ini' => $dist_ini },
    }
);
$test_zilla->build;

like $test_zilla->slurp_file('build/FOO'),
  qr/CPAN Maintainer Pledge/,
  'Pledge file exists';

done_testing;
