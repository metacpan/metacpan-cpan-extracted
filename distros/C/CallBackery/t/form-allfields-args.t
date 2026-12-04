use FindBin;

use lib $FindBin::Bin.'/../thirdparty/lib/perl5';
use lib $FindBin::Bin.'/../lib';

use Mojo::Base -strict;

use Test::More;
use Mojo::Log;

use CallBackery::GuiPlugin::AbstractForm;

# The browser normally appends a {qxLocale => ...} hash to every
# getPluginData call. A call without it (for example one replayed by an
# older frontend after a login prompt) must still load the form instead
# of dying with "Too few arguments".

package TestForm;
use Mojo::Base 'CallBackery::GuiPlugin::AbstractForm', -signatures;

has log => sub { Mojo::Log->new(level => 'fatal') };

has formCfg => sub ($self) {
    return [
        {
            key    => 'plain',
            widget => 'text',
            getter => sub ($plugin) { return 'p' },
        },
    ];
};

package main;

subtest 'allFields with parent form, current form and locale' => sub {
    my $form = TestForm->new;
    my $map = eval {
        $form->getData('allFields', {}, { currentFormData => {} }, { qxLocale => 'de' })
    };
    is($@, '', 'no error');
    is_deeply($map, { plain => 'p' }, 'values returned');
};

subtest 'allFields without the trailing locale hash' => sub {
    my $form = TestForm->new;
    my $map = eval {
        $form->getData('allFields', {}, { currentFormData => {} })
    };
    is($@, '', 'no error');
    is_deeply($map, { plain => 'p' }, 'values returned');
};

done_testing();
