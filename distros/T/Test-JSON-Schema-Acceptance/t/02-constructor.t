# vim: set ts=8 sts=2 sw=2 tw=100 et :
use strict;
use warnings;
use 5.020;
use strictures 2;
use stable 0.031 'postderef';
use experimental 'signatures';
no autovivification warn => qw(fetch store exists delete);
use if "$]" >= 5.022, experimental => 're_strict';
no if "$]" >= 5.031009, feature => 'indirect';
no if "$]" >= 5.033001, feature => 'multidimensional';
no if "$]" >= 5.033006, feature => 'bareword_filehandles';
no if "$]" >= 5.041009, feature => 'smartmatch';

use Test2::Tools::Exception;
use Test::File::ShareDir -share => { -dist => { 'Test-JSON-Schema-Acceptance' => 'share' } };
use Test::JSON::Schema::Acceptance;

use lib 't/lib';
use Helper;

is(
  Test::JSON::Schema::Acceptance->new->specification,
  'draft2020-12',
  '"specification" defaults to latest draft'
);

cmp_result(
  Test::JSON::Schema::Acceptance->new->submodule_status,
  !-f 'share/submodule_status' ? {}
    : {
      commit => re(qr/^[[:xdigit:]]{40} \(Test-JSON-Schema-Acceptance-\d+\.[0-9]{3}-[0-9]+-g[[:xdigit:]]{8}\)\z/a),
      url => '/Volumes/chambord/Users/ether/git/JSON-Schema-Test-Suite.git',
    },
  '"submodule_status" returns correct value for current environment ('.
    (!-f 'share/submodule_status' ? 'in git' : 'in shipped dist').')',
);

is(
  Test::JSON::Schema::Acceptance->new(specification => 'latest')->specification,
  'draft2020-12',
  'latest becomes draft2020-12',
);

foreach my $version (3,4,6,7) {
  is(
    Test::JSON::Schema::Acceptance->new($version)->specification,
    'draft'.$version,
    '->new('.$version.') becomes ->new(specification => \'draft'.$version.'\')',
  );

  is(
    Test::JSON::Schema::Acceptance->new(specification => 'draft'.$version)->specification,
    'draft'.$version,
    '->new(specification => '.$version.') passed through normally',
  );
}

foreach my $version ('a', 2, 'foo') {
  like(
    dies { Test::JSON::Schema::Acceptance->new($version) },
    qr/Value "draft$version" did not pass type constraint/,
    'does not accept version = '.$version,
  );
}

like(
  dies { Test::JSON::Schema::Acceptance->new(test_dir => 'foo') },
  qr/test_dir does not exist: .*foo/,
  'explicit test_dir argument is checked',
);

done_testing;
