# automatically generated file, don't edit



# Copyright 2026 David Cantrell, derived from data from libphonenumber
# http://code.google.com/p/libphonenumber/
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
package Number::Phone::StubCountry::BF;
use base qw(Number::Phone::StubCountry);

use strict;
use warnings;
use utf8;
our $VERSION = 1.20261210201219;

my $formatters = [
                {
                  'format' => '$1 $2 $3 $4',
                  'leading_digits' => '[024-7]',
                  'pattern' => '(\\d{2})(\\d{2})(\\d{2})(\\d{2})'
                }
              ];

my $validators = {
                'fixed_line' => '2[045]\\d{6}',
                'geographic' => '2[045]\\d{6}',
                'mobile' => '
          (?:
            0[1-7]|
            4[4-6]|
            5[0-8]|
            [67]\\d
          )\\d{6}
        ',
                'pager' => '',
                'personal_number' => '',
                'specialrate' => '',
                'toll_free' => '',
                'voip' => ''
              };
my %areanames = ();
$areanames{en} = {"22625", "Kadiogo\,Bazèga\,Nahouri\,Zoundwéogo\,Kourwéogo\,Oubritenga",
"22620", "Balés\,Banwa\,Kossi\,Mouhoun\,Nayala\,Sourou\,Comoé\,Léraba\,Houet\,Kénédougou\,Tuy\,Bougouriba\,Loba\,Noumbiel\,Poni\,Boulkiemdé\,Sanguié\,Sissili\,Ziro",
"22624", "Boulgou\,Koulpélogo\,Kouritenga\,Gnagna\,Gourma\,Komandjari\,Kompienga\,Tapoa\,Ganzourgou\,Bam\,Namentenga\,Sanmatenga\,Loroum\,Passoré\,Yatenga\,Zondoma\,Oudalan\,Séno\,Soum\,Yagha",};
my $timezones = {
               '' => [
                       'Africa/Ouagadougou'
                     ]
             };

    sub new {
      my $class = shift;
      my $number = shift;
      $number =~ s/(^\+226|\D)//g;
      my $self = bless({ country_code => '226', number => $number, formatters => $formatters, validators => $validators, timezones => $timezones, areanames => \%areanames}, $class);
        return $self->is_valid() ? $self : undef;
    }
1;