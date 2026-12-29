use strict;
use warnings;
use Test::More;

plan skip_all => 'Test::Pod 1.14+ required' unless eval 'use Test::Pod 1.14; 1';
all_pod_files_ok();
