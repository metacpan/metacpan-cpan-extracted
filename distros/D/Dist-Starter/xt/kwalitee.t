use Test2::V1 -pragmas, 'done_testing';

use Test2::Require::ReleaseTesting;
use Test2::Require::Module 'Test::Kwalitee';

use Test::Kwalitee 'kwalitee_ok';

# https://github.com/skaji/cpm/issues/210#issuecomment-7919939593
kwalitee_ok;
done_testing
