use v5.14;
use warnings;
use Test::More 0.98;
use Pod::Perldoc::ToFancy;

my $stty = '';
our $tty = 1;
{
    no warnings 'redefine';
    *Pod::Perldoc::ToFancy::_get_stty = sub { $stty };
    *Pod::Perldoc::ToFancy::_stdout_is_tty = sub { $tty };
}

sub fresh { Pod::Perldoc::ToFancy->new }

subtest 'width' => sub {
    local $ENV{MANWIDTH};
    delete $ENV{MANWIDTH};
    $stty = '';
    my $f = fresh;
    $f->width(50);
    is $f->width, 50, 'explicit';
    {
        local $ENV{MANWIDTH} = 80;
        $stty = 'speed 9600 baud; 24 rows; 100 columns;';
        is fresh->width, 80, 'MANWIDTH is used as is';
    }
    $stty = 'speed 9600 baud; 24 rows; 100 columns;';
    is fresh->width, 96, 'stty columns minus runin';
    $stty = '';
    is fresh->width, 76, 'default';
};

subtest 'colormap' => sub {
    my $f = fresh;
    $f->colormap('head1=RD');
    $f->colormap('bold=R');
    is_deeply $f->fancy_options->{colormap}, { head1 => 'RD', bold => 'R' }, 'accumulated';
};

subtest 'base' => sub {
    ok !exists fresh->fancy_options->{base}, 'no base by default';
    my $f = fresh;
    $f->base('Coral');
    is $f->fancy_options->{base}, 'Coral', 'base is passed';
};

subtest 'wall' => sub {
    ok !exists fresh->fancy_options->{wall}, 'no wall by default';
    my $f = fresh;
    $f->wall('TRUE');
    is $f->fancy_options->{wall}, 'TRUE', 'wall is passed';
};

subtest 'mode' => sub {
    ok !exists fresh->fancy_options->{mode}, 'no mode by default';
    my $f = fresh;
    $f->mode('dark');
    is $f->fancy_options->{mode}, 'dark', 'mode is passed';
};

subtest 'theme' => sub {
    local %ENV = %ENV;
    delete $ENV{NO_COLOR};
    $ENV{TERM} = 'xterm-256color';
    is fresh->fancy_options->{theme}, 'quiet', 'quiet by default on a terminal';
    { local $tty = 0;            is fresh->fancy_options->{theme}, 'none', 'default: none if not a terminal' }
    { local $ENV{TERM} = 'dumb'; is fresh->fancy_options->{theme}, 'none', 'default: none with TERM=dumb' }
    { delete local $ENV{TERM};   is fresh->fancy_options->{theme}, 'none', 'default: none without TERM' }
    { local $ENV{NO_COLOR} = 1;  is fresh->fancy_options->{theme}, 'none', 'default: none with NO_COLOR' }
    { local $ENV{NO_COLOR} = ''; is fresh->fancy_options->{theme}, 'quiet', 'empty NO_COLOR is ignored' }
    my $f = fresh;
    $f->theme('quiet');
    is $f->fancy_options->{theme}, 'quiet', 'explicit theme';
    {
        local $tty = 0;
        local $ENV{TERM} = 'dumb';
        is $f->fancy_options->{theme}, 'quiet', 'explicit theme even if not a terminal';
    }
    { local $ENV{NO_COLOR} = 1; is $f->fancy_options->{theme}, 'none', 'NO_COLOR disables explicit theme' }
};

done_testing;
