# Perl 5.26 removed "." from @INC, which is needed to find the bundled inc/.
# Added last so that author mode still prefers an installed Module::Install.
BEGIN { push @INC, '.' }
use inc::Module::Install;

# Set before all_from, which would otherwise derive "5.020" from `use v5.20;`.
# Author mode looks this string up in %Module::CoreList::version, where
# perl 5.20.0's key stringifies to "5.02", so "5.020" dies there.
perl_version '5.02';

RTx 'RT-Extension-ClickToCopy';
all_from 'lib/RT/Extension/ClickToCopy.pm';
license 'gpl_3';

resources(
    repository => 'https://github.com/firefart/RT-Extension-ClickToCopy.git',
    bugtracker =>
        'https://github.com/firefart/RT-Extension-ClickToCopy/issues',
    license => 'https://opensource.org/licenses/gpl-3.0.html',
);

requires_rt('6.0.0');

WriteAll;
