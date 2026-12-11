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
package Number::Phone::StubCountry::ZW;
use base qw(Number::Phone::StubCountry);

use strict;
use warnings;
use utf8;
our $VERSION = 1.20261210201220;

my $formatters = [
                {
                  'format' => '$1 $2',
                  'leading_digits' => '80',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{3})(\\d{4})'
                },
                {
                  'format' => '$1 $2 $3',
                  'leading_digits' => '29[013-9]',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{2})(\\d{3})(\\d{3,4})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '
            [256]|
            39|
            8[13-59]
          ',
                  'national_rule' => '(0$1)',
                  'pattern' => '(\\d{2})(\\d{7})'
                },
                {
                  'format' => '$1 $2 $3',
                  'leading_digits' => '7',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{2})(\\d{3})(\\d{4})'
                },
                {
                  'format' => '$1 $2 $3',
                  'leading_digits' => '3',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{3})(\\d{3})(\\d{3,4})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '8',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{4})(\\d{6})'
                }
              ];

my $validators = {
                'fixed_line' => '
          (?:
            2(?:
              02[014]|
              (?:
                42|
                9\\d
              )\\d|
              [56]20|
              72[03]
            )|
            3(?:
              123|
              92\\d
            )|
            5(?:
              42\\d|
              525
            )|
            6(?:
              [16-8]21|
              52[013]
            )|
            8(?:
              [1349]28|
              523
            )
          )\\d{5}
        ',
                'geographic' => '
          (?:
            2(?:
              02[014]|
              (?:
                42|
                9\\d
              )\\d|
              [56]20|
              72[03]
            )|
            3(?:
              123|
              92\\d
            )|
            5(?:
              42\\d|
              525
            )|
            6(?:
              [16-8]21|
              52[013]
            )|
            8(?:
              [1349]28|
              523
            )
          )\\d{5}
        ',
                'mobile' => '
          7(?:
            [1278]\\d|
            3[1-9]|
            51|
            9[01]
          )\\d{6}
        ',
                'pager' => '',
                'personal_number' => '',
                'specialrate' => '',
                'toll_free' => '
          80(?:
            [01]\\d|
            20|
            8[0-8]
          )\\d{3}
        ',
                'voip' => '
          86(?:
            1[12]|
            22|
            30|
            44|
            55|
            77|
            8[368]
          )\\d{6}
        '
              };
my %areanames = ();
$areanames{en} = {"263812847", "Binga",
"26320200", "Odzi",
"263612141", "Makuti",
"263392366", "Mataga",
"26324214", "Arcturus",
"263842808", "West\ Nicholson",
"2632421", "Chitungwiza",
"2632024", "Penhalonga",
"263252055", "Nyazura",
"26329", "Bulawayo",
"26366217", "Guruve",
"2636523", "Marondera",
"263542548", "Lalapanzi",
"26383", "Victoria\ Falls",
"26368216", "Sanyati",
"263272317", "Checheche",
"263242150", "Beatrice",
"26389280", "Plumtree",
"26324215", "Norton",
"263292804", "Figtree",
"263292809", "Matopos",
"263552557", "Munyati",
"26366216", "Mvurwi",
"26361215", "Karoi",
"263392380", "Nyaningwe",
"2636121", "Kariba",
"26339230", "Gutu",
"263662137", "Shamva",
"263292800", "Esigodini",
"263612140", "Chirundu",
"263672198", "Raffingora",
"263392", "Masvingo",
"263292802", "Shangani",
"26324213", "Ruwa",
"263312370", "Ngundu",
"26325207", "Headlands",
"26366210", "Bindura\/Centenary",
"2632021", "Dangamvura",
"2638428", "Gwanda",
"263392323", "Nyika",
"26326208", "Juliasdale",
"26366218", "Glendale",
"263552558", "Nkayi",
"263392360", "Mberengwa",
"2636520", "Beatrice",
"263262098", "Nyanga",
"26339245", "Mashava",
"263312337", "Rutenga",
"263292861", "Tsholotsho",
"26329246", "Bellevue",
"263812835", "Dete",
"263242", "Harare",
"26325206", "Murambinda",
"263682189", "Chakari",
"26365208", "Wedza",
"263292821", "Nyamandlovu",
"263652080", "Macheke",
"26366214", "Banket",
"263272046", "Chipangayi",
"2632620", "Chimanimani",
"26331233", "Triangle",
"26366215", "Banket",
"26327203", "Birchenough\ Bridge",
"2632723", "Mutoko",
"26365213", "Mutoko",
"26355259", "Gokwe",
"263542532", "Mvuma",
"26368215", "Chegutu",
"263812875", "Jotsholo",
"263842801", "Filabusi",
"263392308", "Chatsworth",
"2636821", "Kadoma\/Selous",
"263812856", "Lupane",
"263842835", "Collen\ Bawn",
"26366212", "Mount\ Darwin",
"263672136", "Trelawney",
"263292803", "Turkmine",
"26367215", "Murombedzi",
"263292807", "Kezi",
"2632020", "Mutare",
"26327205", "Chimanimani",
"26366213", "Banket",
"263672192", "Darwendale",
"2635525", "Battle\ Fields\/Kwekwe\/Redcliff",
"26367214", "Banket\/Mhangura",
"2636721", "Chinhoyi",
"26327204", "Chipinge",
"2632720", "Mutoko",
"2633123", "Chiredzi",
"2636521", "Murewa",
"26354252", "Shurugwi",
"2632520", "Rusape",
"263542", "Gweru",
"26354212", "Chivhu",
"26339235", "Zvishavane",
"263672196", "Mutorashanga",
"26326209", "Hauna",
"26385", "BeitBridge",
"26366219", "Christon\ Bank\/Concession\/Mazowe",
"26329252", "Luveve",
"26339234", "Jerera",
"2638128", "Baobab\/Hwange",
"26366211", "Banket",};
my $timezones = {
               '' => [
                       'Africa/Harare'
                     ]
             };

    sub new {
      my $class = shift;
      my $number = shift;
      $number =~ s/(^\+263|\D)//g;
      my $self = bless({ country_code => '263', number => $number, formatters => $formatters, validators => $validators, timezones => $timezones, areanames => \%areanames}, $class);
      return $self if ($self->is_valid());
      $number =~ s/^(?:0)//;
      $self = bless({ country_code => '263', number => $number, formatters => $formatters, validators => $validators, areanames => \%areanames}, $class);
      return $self->is_valid() ? $self : undef;
    }
1;