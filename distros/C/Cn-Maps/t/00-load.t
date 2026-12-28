# Cn::Maps loads, and exports plot_states only when asked.
require 5.014;
use strict;
use warnings FATAL => 'all';
use Test::More;

package Asks { use Cn::Maps 'plot_states' }
package Quiet { use Cn::Maps }
ok(Asks->can('plot_states'), 'plot_states is exported on request');
ok(!Quiet->can('plot_states'), 'nothing is exported by default');
like($Cn::Maps::VERSION, qr/\A\d+\.\d+\z/, 'it has a version');
done_testing;
