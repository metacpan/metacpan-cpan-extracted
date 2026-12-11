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
package Number::Phone::StubCountry::GB;
use base qw(Number::Phone::StubCountry);

use strict;
use warnings;
use utf8;
our $VERSION = 1.20261210201219;

my $formatters = [
                {
                  'format' => '$1 $2',
                  'leading_digits' => '8001111',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{3})(\\d{4})'
                },
                {
                  'format' => '$1 $2 $3',
                  'leading_digits' => '845464',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{3})(\\d{2})(\\d{2})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '800',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{3})(\\d{6})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '
            1(?:
              3873|
              5(?:
                242|
                39[4-6]
              )|
              (?:
                697|
                768
              )[347]|
              9467
            )
          ',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{5})(\\d{4,5})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '
            1(?:
              [2-69][02-9]|
              [78]
            )
          ',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{4})(\\d{5,6})'
                },
                {
                  'format' => '$1 $2 $3',
                  'leading_digits' => '
            [25]|
            7(?:
              0|
              6(?:
                [03-9]|
                2[356]
              )
            )
          ',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{2})(\\d{4})(\\d{4})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '7',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{4})(\\d{6})'
                },
                {
                  'format' => '$1 $2 $3',
                  'leading_digits' => '[1389]',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{3})(\\d{3})(\\d{4})'
                }
              ];

my $validators = {
                'fixed_line' => '
          (?:
            1(?:
              1(?:
                3(?:
                  [0-58]\\d\\d|
                  73[0-5]
                )|
                4(?:
                  (?:
                    [0-5]\\d|
                    70
                  )\\d|
                  69[7-9]
                )|
                (?:
                  (?:
                    5[0-26-9]|
                    [78][0-49]
                  )\\d|
                  6(?:
                    [0-4]\\d|
                    5[01]
                  )
                )\\d
              )|
              (?:
                2(?:
                  (?:
                    0[024-9]|
                    2[3-9]|
                    3[3-79]|
                    4[1-689]|
                    [58][02-9]|
                    6[0-47-9]|
                    7[013-9]|
                    9\\d
                  )\\d|
                  1(?:
                    [0-7]\\d|
                    8[0-3]
                  )
                )|
                (?:
                  3(?:
                    0\\d|
                    1[0-8]|
                    [25][02-9]|
                    3[02-579]|
                    [468][0-46-9]|
                    7[1-35-79]|
                    9[2-578]
                  )|
                  4(?:
                    0[03-9]|
                    [137]\\d|
                    [28][02-57-9]|
                    4[02-69]|
                    5[0-8]|
                    [69][0-79]
                  )|
                  5(?:
                    0[1-35-9]|
                    [16]\\d|
                    2[024-9]|
                    3[015689]|
                    4[02-9]|
                    5[03-9]|
                    7[0-35-9]|
                    8[0-468]|
                    9[0-57-9]
                  )|
                  6(?:
                    0[034689]|
                    1\\d|
                    2[0-35689]|
                    [38][013-9]|
                    4[1-467]|
                    5[0-69]|
                    6[13-9]|
                    7[0-8]|
                    9[0-24578]
                  )|
                  7(?:
                    0[0246-9]|
                    2\\d|
                    3[0236-8]|
                    4[03-9]|
                    5[0-46-9]|
                    6[013-9]|
                    7[0-35-9]|
                    8[024-9]|
                    9[02-9]
                  )|
                  8(?:
                    0[35-9]|
                    2[1-57-9]|
                    3[02-578]|
                    4[0-578]|
                    5[124-9]|
                    6[2-69]|
                    7\\d|
                    8[02-9]|
                    9[02569]
                  )|
                  9(?:
                    0[02-589]|
                    [18]\\d|
                    2[02-689]|
                    3[1-57-9]|
                    4[2-9]|
                    5[0-579]|
                    6[2-47-9]|
                    7[0-24578]|
                    9[2-57]
                  )
                )\\d
              )\\d
            )|
            2(?:
              0[013478]|
              3[0189]|
              4[017]|
              8[0-46-9]|
              9[0-2]
            )\\d{3}
          )\\d{4}|
          1(?:
            2(?:
              0(?:
                46[1-4]|
                87[2-9]
              )|
              545[1-79]|
              76(?:
                2\\d|
                3[1-8]|
                6[1-6]
              )|
              9(?:
                7(?:
                  2[0-4]|
                  3[2-5]
                )|
                8(?:
                  2[2-8]|
                  7[0-47-9]|
                  8[3-5]
                )
              )
            )|
            3(?:
              6(?:
                38[2-5]|
                47[23]
              )|
              8(?:
                47[04-9]|
                64[0157-9]
              )
            )|
            4(?:
              044[1-7]|
              20(?:
                2[23]|
                8\\d
              )|
              6(?:
                0(?:
                  30|
                  5[2-57]|
                  6[1-8]|
                  7[2-8]
                )|
                140
              )|
              8(?:
                052|
                87[1-3]
              )
            )|
            5(?:
              2(?:
                4(?:
                  3[2-79]|
                  6\\d
                )|
                76\\d
              )|
              6(?:
                26[06-9]|
                686
              )
            )|
            6(?:
              06(?:
                4\\d|
                7[4-79]
              )|
              295[5-7]|
              35[34]\\d|
              47(?:
                24|
                61
              )|
              59(?:
                5[08]|
                6[67]|
                74
              )|
              9(?:
                55[0-4]|
                77[23]
              )
            )|
            7(?:
              26(?:
                6[13-9]|
                7[0-7]
              )|
              (?:
                442|
                688
              )\\d|
              50(?:
                2[0-3]|
                [3-68]2|
                76
              )
            )|
            8(?:
              27[56]\\d|
              37(?:
                5[2-5]|
                8[239]
              )|
              843[2-58]
            )|
            9(?:
              0(?:
                0(?:
                  6[1-8]|
                  85
                )|
                52\\d
              )|
              3583|
              4(?:
                66[1-8]|
                9(?:
                  2[01]|
                  81
                )
              )|
              63(?:
                23|
                3[1-4]
              )|
              9561
            )
          )\\d{3}
        ',
                'geographic' => '
          (?:
            1(?:
              1(?:
                3(?:
                  [0-58]\\d\\d|
                  73[0-5]
                )|
                4(?:
                  (?:
                    [0-5]\\d|
                    70
                  )\\d|
                  69[7-9]
                )|
                (?:
                  (?:
                    5[0-26-9]|
                    [78][0-49]
                  )\\d|
                  6(?:
                    [0-4]\\d|
                    5[01]
                  )
                )\\d
              )|
              (?:
                2(?:
                  (?:
                    0[024-9]|
                    2[3-9]|
                    3[3-79]|
                    4[1-689]|
                    [58][02-9]|
                    6[0-47-9]|
                    7[013-9]|
                    9\\d
                  )\\d|
                  1(?:
                    [0-7]\\d|
                    8[0-3]
                  )
                )|
                (?:
                  3(?:
                    0\\d|
                    1[0-8]|
                    [25][02-9]|
                    3[02-579]|
                    [468][0-46-9]|
                    7[1-35-79]|
                    9[2-578]
                  )|
                  4(?:
                    0[03-9]|
                    [137]\\d|
                    [28][02-57-9]|
                    4[02-69]|
                    5[0-8]|
                    [69][0-79]
                  )|
                  5(?:
                    0[1-35-9]|
                    [16]\\d|
                    2[024-9]|
                    3[015689]|
                    4[02-9]|
                    5[03-9]|
                    7[0-35-9]|
                    8[0-468]|
                    9[0-57-9]
                  )|
                  6(?:
                    0[034689]|
                    1\\d|
                    2[0-35689]|
                    [38][013-9]|
                    4[1-467]|
                    5[0-69]|
                    6[13-9]|
                    7[0-8]|
                    9[0-24578]
                  )|
                  7(?:
                    0[0246-9]|
                    2\\d|
                    3[0236-8]|
                    4[03-9]|
                    5[0-46-9]|
                    6[013-9]|
                    7[0-35-9]|
                    8[024-9]|
                    9[02-9]
                  )|
                  8(?:
                    0[35-9]|
                    2[1-57-9]|
                    3[02-578]|
                    4[0-578]|
                    5[124-9]|
                    6[2-69]|
                    7\\d|
                    8[02-9]|
                    9[02569]
                  )|
                  9(?:
                    0[02-589]|
                    [18]\\d|
                    2[02-689]|
                    3[1-57-9]|
                    4[2-9]|
                    5[0-579]|
                    6[2-47-9]|
                    7[0-24578]|
                    9[2-57]
                  )
                )\\d
              )\\d
            )|
            2(?:
              0[013478]|
              3[0189]|
              4[017]|
              8[0-46-9]|
              9[0-2]
            )\\d{3}
          )\\d{4}|
          1(?:
            2(?:
              0(?:
                46[1-4]|
                87[2-9]
              )|
              545[1-79]|
              76(?:
                2\\d|
                3[1-8]|
                6[1-6]
              )|
              9(?:
                7(?:
                  2[0-4]|
                  3[2-5]
                )|
                8(?:
                  2[2-8]|
                  7[0-47-9]|
                  8[3-5]
                )
              )
            )|
            3(?:
              6(?:
                38[2-5]|
                47[23]
              )|
              8(?:
                47[04-9]|
                64[0157-9]
              )
            )|
            4(?:
              044[1-7]|
              20(?:
                2[23]|
                8\\d
              )|
              6(?:
                0(?:
                  30|
                  5[2-57]|
                  6[1-8]|
                  7[2-8]
                )|
                140
              )|
              8(?:
                052|
                87[1-3]
              )
            )|
            5(?:
              2(?:
                4(?:
                  3[2-79]|
                  6\\d
                )|
                76\\d
              )|
              6(?:
                26[06-9]|
                686
              )
            )|
            6(?:
              06(?:
                4\\d|
                7[4-79]
              )|
              295[5-7]|
              35[34]\\d|
              47(?:
                24|
                61
              )|
              59(?:
                5[08]|
                6[67]|
                74
              )|
              9(?:
                55[0-4]|
                77[23]
              )
            )|
            7(?:
              26(?:
                6[13-9]|
                7[0-7]
              )|
              (?:
                442|
                688
              )\\d|
              50(?:
                2[0-3]|
                [3-68]2|
                76
              )
            )|
            8(?:
              27[56]\\d|
              37(?:
                5[2-5]|
                8[239]
              )|
              843[2-58]
            )|
            9(?:
              0(?:
                0(?:
                  6[1-8]|
                  85
                )|
                52\\d
              )|
              3583|
              4(?:
                66[1-8]|
                9(?:
                  2[01]|
                  81
                )
              )|
              63(?:
                23|
                3[1-4]
              )|
              9561
            )
          )\\d{3}
        ',
                'mobile' => '
          7(?:
            457[0-57-9]|
            700[01]|
            911[028]
          )\\d{5}|
          7(?:
            [1-3]\\d\\d|
            4(?:
              [0-46-9]\\d|
              5[0-689]
            )|
            5(?:
              0[0-8]|
              [13-9]\\d|
              2[0-35-9]
            )|
            7(?:
              0[1-9]|
              [1-7]\\d|
              8[02-9]|
              9[0-689]
            )|
            8(?:
              [014-9]\\d|
              [23][0-8]
            )|
            9(?:
              [024-9]\\d|
              1[02-9]|
              3[0-689]
            )
          )\\d{6}
        ',
                'pager' => '
          76(?:
            464|
            652
          )\\d{5}|
          76(?:
            0[0-28]|
            2[356]|
            34|
            4[01347]|
            5[49]|
            6[0-369]|
            77|
            8[14]|
            9[139]
          )\\d{6}
        ',
                'personal_number' => '70\\d{8}',
                'specialrate' => '(
          (?:
            8(?:
              4[2-5]|
              7[0-3]
            )|
            9(?:
              [01]\\d|
              8[2-49]
            )
          )\\d{7}|
          845464\\d
        )|(
          (?:
            3[0347]|
            55
          )\\d{8}
        )',
                'toll_free' => '
          80[08]\\d{7}|
          800\\d{6}|
          8001111
        ',
                'voip' => '56\\d{8}'
              };
my %areanames = ();
$areanames{en} = {"441684", "Malvern",
"441934", "Weston\-super\-Mare",
"441673", "Market\ Rasen",
"4418476", "Tongue",
"441463", "Inverness",
"441565", "Knutsford",
"4418479", "Tongue",
"441337", "Ladybank",
"441914", "Tyneside",
"4414371", "Haverfordwest\/Clynderwen\ \(Clunderwen\)",
"4414342", "Bellingham",
"441397", "Fort\ William",
"441287", "Guisborough",
"441405", "Goole",
"441206", "Colchester",
"441479", "Grantown\-on\-Spey",
"441300", "Cerne\ Abbas",
"441834", "Narberth",
"441644", "New\ Galloway",
"441241", "Arbroath",
"441994", "St\ Clears",
"441503", "Looe",
"441268", "Basildon",
"441669", "Rothbury",
"442824", "Northern\ Ireland",
"4414340", "Bellingham\/Haltwhistle\/Hexham",
"442844", "Downpatrick",
"441708", "Romford",
"441878", "Lochboisdale",
"441257", "Coppull",
"441400", "Honington",
"441431", "Helmsdale",
"441624", "Isle\ of\ Man",
"441379", "Diss",
"441572", "Oakham",
"441305", "Dorchester",
"44114703", "Sheffield",
"441497", "Hay\-on\-Wye",
"441766", "Porthmadog",
"4418904", "Coldstream",
"4414347", "Hexham",
"4418519", "Great\ Bernera",
"441654", "Machynlleth",
"441227", "Canterbury",
"4418516", "Great\ Bernera",
"441560", "Moscow",
"442884", "Northern\ Ireland",
"441363", "Crediton",
"441978", "Wrexham",
"4418908", "Coldstream",
"441491", "Henley\-on\-Thames",
"441306", "Dorking",
"4415394", "Hawkshead",
"441297", "Axminster",
"441765", "Ripon",
"441387", "Dumfries",
"441869", "Bicester",
"441341", "Barmouth",
"441457", "Glossop",
"441984", "Watchet\ \(Williton\)",
"441200", "Clitheroe",
"441844", "Thame",
"441634", "Medway",
"4418477", "Tongue",
"441368", "Dunbar",
"441969", "Leyburn",
"441381", "Fortrose",
"441944", "West\ Heslerton",
"441884", "Tiverton",
"441291", "Chepstow",
"441694", "Church\ Stretton",
"441873", "Abergavenny",
"4418512", "Stornoway",
"4418510", "Great\ Bernera\/Stornoway",
"441451", "Stow\-on\-the\-Wold",
"441347", "Easingwold",
"441427", "Gainsborough",
"441237", "Bideford",
"4416868", "Newtown",
"441566", "Launceston",
"441854", "Ullapool",
"441141", "Sheffield",
"441327", "Daventry",
"441772", "Preston",
"4418470", "Thurso\/Tongue",
"441924", "Wakefield",
"441481", "Guernsey",
"4418472", "Thurso",
"442894", "Antrim",
"441263", "Cromer",
"441508", "Brooke",
"441279", "Bishops\ Stortford",
"4414305", "North\ Cave",
"441357", "Strathaven",
"441824", "Ruthin",
"4414349", "Bellingham",
"4418517", "Stornoway",
"4416864", "Llanidloes",
"441760", "Swaffham",
"441678", "Bala",
"44280", "Northern\ Ireland",
"441954", "Madingley",
"442311", "Southampton",
"441487", "Warboys",
"441205", "Boston",
"441902", "Wolverhampton",
"441406", "Holbeach",
"4414346", "Hexham",
"441670", "Morpeth",
"441768", "Penrith",
"441591", "Llanwrtyd\ Wells",
"441460", "Chard",
"44114705", "Sheffield",
"44247", "Coventry",
"441787", "Sudbury",
"441706", "Rochdale",
"441876", "Lochmaddy",
"441597", "Llandrindod\ Wells",
"441747", "Shaftesbury",
"441472", "Grimsby",
"441531", "Ledbury",
"441303", "Folkestone",
"4414235", "Harrogate",
"4420", "London",
"441579", "Liskeard",
"441403", "Horsham",
"441372", "Esher",
"441505", "Johnstone",
"441727", "St\ Albans",
"441751", "Pickering",
"441675", "Coleshill",
"441465", "Girvan",
"4414343", "Haltwhistle",
"441360", "Killearn",
"441208", "Bodmin",
"441563", "Kilmarnock",
"442870", "Coleraine",
"44114709", "Sheffield",
"441721", "Peebles",
"441609", "Northallerton",
"441757", "Selby",
"441506", "Bathgate",
"4418473", "Thurso",
"4413394", "Ballater",
"4419751", "Alford\ \(Aberdeen\)\/Strathdon",
"441862", "Tain",
"4415242", "Hornby",
"441737", "Redhill",
"44114707", "Sheffield",
"441970", "Aberystwyth",
"441568", "Leominster",
"4413398", "Aboyne",
"441408", "Golspie",
"441581", "New\ Luce",
"441700", "Rothesay",
"441870", "Isle\ of\ Benbecula",
"44286", "Northern\ Ireland",
"441676", "Meriden",
"4416973", "Wigton",
"441466", "Huntly",
"441797", "Rye",
"441962", "Winchester",
"441547", "Knighton",
"4415075", "Spilsby\ \(Horncastle\)",
"441366", "Downham\ Market",
"441527", "Redditch",
"441875", "Tranent",
"441779", "Peterhead",
"441809", "Tomdoun",
"441260", "Congleton",
"44114700", "Sheffield",
"4412298", "Barrow\-in\-Furness",
"441308", "Bridport",
"441909", "Worksop",
"441557", "Kirkcudbright",
"44117", "Bristol",
"4419645", "Hornsea",
"4413885", "Stanhope\ \(Eastgate\)",
"441763", "Royston",
"4412294", "Barrow\-in\-Furness",
"4418513", "Stornoway",
"441792", "Swansea",
"441967", "Strontian",
"441542", "Keith",
"4415070", "Louth\/Alford\ \(Lincs\)\/Spilsby\ \(Horncastle\)",
"4419647", "Patrington",
"441653", "Malton",
"441988", "Wigtown",
"441638", "Newmarket",
"441848", "Thornhill",
"441364", "Ashburton",
"442883", "Northern\ Ireland",
"4414303", "North\ Cave",
"4415072", "Spilsby\ \(Horncastle\)",
"441429", "Hartlepool",
"441239", "Cardigan",
"441349", "Dingwall",
"441948", "Whitchurch",
"441888", "Turriff",
"441698", "Motherwell",
"442843", "Newcastle\ \(Co\.\ Down\)",
"441299", "Bewdley",
"441623", "Mansfield",
"441389", "Dumbarton",
"441732", "Sevenoaks",
"441582", "Luton",
"4417684", "Pooley\ Bridge",
"441359", "Pakenham",
"441277", "Brentwood",
"4413882", "Stanhope\ \(Eastgate\)",
"441858", "Market\ Harborough",
"4419642", "Hornsea",
"4414236", "Harrogate",
"4415077", "Louth",
"4419640", "Hornsea\/Patrington",
"44151", "Liverpool",
"442898", "Belfast",
"441643", "Minehead",
"441833", "Barnard\ Castle",
"441993", "Witney",
"441489", "Bishops\ Waltham",
"4414239", "Boroughbridge",
"4413880", "Bishop\ Auckland\/Stanhope\ \(Eastgate\)",
"441928", "Runcorn",
"442823", "Northern\ Ireland",
"441933", "Wellingborough",
"441683", "Moffat",
"44114701", "Sheffield",
"441449", "Stowmarket",
"442838", "Portadown",
"441674", "Montrose",
"441271", "Barnstaple",
"441329", "Fareham",
"441828", "Coupar\ Angus",
"441464", "Insch",
"441913", "Durham",
"441522", "Lincoln",
"441823", "Taunton",
"441289", "Berwick\-upon\-Tweed",
"4419649", "Hornsea",
"441688", "Isle\ of\ Mull\ \-\ Tobermory",
"441938", "Welshpool",
"4414230", "Harrogate\/Boroughbridge",
"4414232", "Harrogate",
"441477", "Holmes\ Chapel",
"441918", "Tyneside",
"4419646", "Patrington",
"441953", "Wymondham",
"441667", "Nairn",
"441592", "Kirkcaldy",
"441782", "Stoke\-on\-Trent",
"441923", "Watford",
"441249", "Chippenham",
"442828", "Larne",
"441471", "Isle\ of\ Skye\ \-\ Broadford",
"441838", "Dalmally",
"442893", "Ballyclare",
"441264", "Andover",
"4412291", "Barrow\-in\-Furness\/Millom",
"441661", "Prudhoe",
"441752", "Plymouth",
"441628", "Maidenhead",
"4413391", "Aboyne\/Ballater",
"4419754", "Alford\ \(Aberdeen\)",
"4415076", "Louth",
"441883", "Caterham",
"441943", "Guiseley",
"442848", "Northern\ Ireland",
"441371", "Great\ Dunmow",
"441439", "Helmsley",
"441704", "Southport",
"441874", "Brecon",
"4414237", "Harrogate",
"4415079", "Alford\ \(Lincs\)",
"441722", "Salisbury",
"441377", "Driffield",
"441259", "Alloa",
"442867", "Lisnaskea",
"4419758", "Strathdon",
"441843", "Thanet",
"441633", "Newport",
"441499", "Inveraray",
"441983", "Isle\ of\ Wight",
"442888", "Northern\ Ireland",
"441974", "Llanon",
"441895", "Uxbridge",
"441342", "East\ Grinstead",
"441926", "Warwick",
"441935", "Yeovil",
"441685", "Merthyr\ Tydfil",
"441422", "Halifax",
"4418515", "Stornoway",
"441650", "Cemmaes\ Road",
"442896", "Belfast",
"44238", "Southampton",
"4414307", "Market\ Weighton",
"4418901", "Coldstream\/Ayton",
"441856", "Orkney",
"442880", "Carrickmore",
"44113", "Leeds",
"441564", "Lapworth",
"441799", "Saffron\ Walden",
"4419643", "Patrington",
"441915", "Sunderland",
"441549", "Lairg",
"441452", "Gloucester",
"442840", "Banbridge",
"44141", "Glasgow",
"441404", "Honiton",
"441620", "North\ Berwick",
"441292", "Ayr",
"441995", "Garstang",
"441382", "Dundee",
"441835", "St\ Boswells",
"442825", "Ballymena",
"441559", "Llandysul",
"442845", "Northern\ Ireland",
"4414302", "North\ Cave",
"4415073", "Louth",
"441986", "Bungay",
"441636", "Newark\-on\-Trent",
"441482", "Kingston\-upon\-Hull",
"441625", "Macclesfield",
"44131", "Edinburgh",
"4414374", "Clynderwen\ \(Clunderwen\)",
"441830", "Kirkwhelpington",
"441771", "Maud",
"441304", "Dover",
"441142", "Sheffield",
"44114702", "Sheffield",
"442820", "Ballycastle",
"4414300", "North\ Cave\/Market\ Weighton",
"441352", "Mold",
"441680", "Isle\ of\ Mull\ \-\ Craignure",
"441529", "Sleaford",
"441655", "Maybole",
"441777", "Retford",
"441807", "Ballindalloch",
"442885", "Ballygawley",
"4418475", "Thurso",
"4414378", "Haverfordwest",
"441322", "Dartford",
"441946", "Whitehaven",
"441886", "Bromyard\ \(Knightwick\/Leigh\ Sinton\)",
"441910", "Tyneside\/Durham\/Sunderland",
"441442", "Hemel\ Hempstead",
"441599", "Kyle",
"4414309", "Market\ Weighton",
"441749", "Shepton\ Mallet",
"4414345", "Haltwhistle",
"442830", "Newry",
"441764", "Crieff",
"44118", "Reading",
"442846", "Northern\ Ireland",
"441950", "Sandwick",
"4414306", "Market\ Weighton",
"441392", "Exeter",
"441626", "Newton\ Abbot",
"441635", "Newbury",
"441845", "Thirsk",
"441282", "Burnley",
"441985", "Warminster",
"44239", "Portsmouth",
"442886", "Cookstown",
"4416861", "Newtown\/Llanidloes",
"441695", "Skelmersdale",
"441332", "Derby",
"441885", "Pencombe",
"441945", "Wisbech",
"441242", "Cheltenham",
"441920", "Ware",
"441789", "Stratford\-upon\-Avon",
"441539", "Kendal",
"441656", "Bridgend",
"442890", "Belfast",
"441855", "Ballachulish",
"4414233", "Boroughbridge",
"441690", "Betws\-y\-Coed",
"441571", "Lochinver",
"441880", "Tarbert",
"441916", "Tyneside",
"441896", "Galashiels",
"441432", "Hereford",
"441925", "Warrington",
"441759", "Pocklington",
"442895", "Belfast",
"441492", "Colwyn\ Bay",
"44115", "Nottingham",
"441646", "Milford\ Haven",
"441825", "Uckfield",
"441577", "Kinross",
"442826", "Northern\ Ireland",
"441955", "Wick",
"441252", "Aldershot",
"44241", "Coventry",
"44121", "Birmingham",
"441204", "Bolton",
"441980", "Amesbury",
"441630", "Market\ Drayton",
"441840", "Camelford",
"441729", "Settle",
"4418474", "Thurso",
"441912", "Tyneside",
"441320", "Fort\ Augustus",
"441440", "Haverhill",
"441748", "Richmond",
"441598", "Lynton",
"4413393", "Aboyne",
"441761", "Temple\ Cloud",
"44281", "Northern\ Ireland",
"442310", "Portsmouth",
"44283", "Northern\ Ireland",
"441892", "Tunbridge\ Wells",
"441235", "Abingdon",
"441932", "Weybridge",
"441425", "Ringwood",
"441226", "Barnsley",
"441436", "Helensburgh",
"4416860", "Newtown\/Llanidloes",
"4414375", "Clynderwen\ \(Clunderwen\)",
"441140", "Sheffield",
"441350", "Dunkeld",
"442822", "Northern\ Ireland",
"441553", "Kings\ Lynn",
"4418478", "Thurso",
"441496", "Port\ Ellen",
"441992", "Lea\ Valley",
"441767", "Sandy",
"441295", "Banbury",
"441642", "Middlesbrough",
"441832", "Clopton",
"4416974", "Raughton\ Head",
"441480", "Huntingdon",
"441256", "Basingstoke",
"441788", "Rugby",
"441455", "Hinckley",
"441538", "Ipstones",
"4416862", "Llanidloes",
"44291", "Cardiff",
"441355", "East\ Kilbride",
"441145", "Sheffield",
"441290", "Cumnock",
"441733", "Peterborough",
"441583", "Carradale",
"441380", "Devizes",
"4418909", "Ayton",
"4418518", "Stornoway",
"441485", "Hunstanton",
"4418906", "Ayton",
"441758", "Pwllheli",
"441622", "Maidstone",
"441286", "Caernarfon",
"441450", "Hawick",
"441207", "Consett",
"442842", "Kircubbin",
"441445", "Gairloch",
"441246", "Chesterfield",
"441325", "Darlington",
"442882", "Omagh",
"441652", "Brigg",
"441728", "Saxmundham",
"4412293", "Millom",
"4416867", "Llanidloes",
"4418514", "Great\ Bernera",
"44161", "Manchester",
"441543", "Cannock",
"441793", "Swindon",
"441340", "Craigellachie\ \(Aberlour\)",
"441420", "Alton",
"441604", "Northampton",
"441395", "Budleigh\ Salterton",
"4415396", "Sedbergh",
"441842", "Thetford",
"441982", "Builth\ Wells",
"441285", "Cirencester",
"441250", "Blairgowrie",
"441407", "Holyhead",
"4418902", "Coldstream",
"441146", "Sheffield",
"441356", "Brechin",
"441548", "Kingsbridge",
"441798", "Pulborough",
"441561", "Laurencekirk",
"4418900", "Coldstream\/Ayton",
"441490", "Corwen",
"441723", "Scarborough",
"441588", "Bishops\ Castle",
"441738", "Perth",
"441692", "North\ Walsham",
"441567", "Killin",
"441882", "Kinloch\ Rannoch",
"441326", "Falmouth",
"441942", "Wigan",
"441245", "Chelmsford",
"441446", "Barry",
"441335", "Ashbourne",
"441753", "Slough",
"4418907", "Ayton",
"442892", "Lisburn",
"441435", "Heathfield",
"441558", "Llandeilo",
"441922", "Walsall",
"441225", "Bath",
"441346", "Fraserburgh",
"441236", "Coatbridge",
"441330", "Banchory",
"441301", "Arrochar",
"441852", "Kilmelford",
"4414348", "Hexham",
"4419467", "Gosforth",
"4414301", "North\ Cave\/Market\ Weighton",
"4416866", "Newtown",
"441743", "Shrewsbury",
"441593", "Lybster",
"441280", "Buckingham",
"441904", "York",
"441456", "Glenurquhart",
"441952", "Telford",
"441255", "Clacton\-on\-Sea",
"441528", "Laggan",
"441307", "Forfar",
"44292", "Cardiff",
"4414344", "Bellingham",
"4416869", "Newtown",
"441296", "Aylesbury",
"441495", "Pontypool",
"441822", "Tavistock",
"441386", "Evesham",
"441899", "Biggar",
"441443", "Pontypridd",
"441323", "Eastbourne",
"441520", "Lochcarron",
"441689", "Orpington",
"441939", "Wem",
"441288", "Bude",
"4414231", "Harrogate\/Boroughbridge",
"441756", "Skipton",
"441398", "Dulverton",
"44114704", "Sheffield",
"4413397", "Ballater",
"441267", "Carmarthen",
"441795", "Sittingbourne",
"441545", "Llanarth",
"441919", "Durham",
"441550", "Llandovery",
"4412292", "Barrow\-in\-Furness",
"441353", "Ely",
"441143", "Sheffield",
"441726", "St\ Austell",
"441483", "Guildford",
"441474", "Gravesend",
"4412290", "Barrow\-in\-Furness\/Millom",
"442829", "Kilrea",
"441248", "Bangor\ \(Gwynedd\)",
"441664", "Melton\ Mowbray",
"441261", "Banff",
"442849", "Northern\ Ireland",
"441228", "Carlisle",
"441438", "Stevenage",
"441555", "Lanark",
"4413390", "Aboyne\/Ballater",
"441383", "Dunfermline",
"441871", "Castlebay",
"441580", "Cranbrook",
"441730", "Petersfield",
"441293", "Crawley",
"441629", "Matlock",
"441746", "Bridgnorth",
"441977", "Pontefract",
"4413392", "Aboyne",
"441453", "Dursley",
"441786", "Stirling",
"441536", "Kettering",
"441525", "Leighton\ Buzzard",
"441258", "Blandford",
"441707", "Welwyn\ Garden\ City",
"441659", "Sanquhar",
"441877", "Callander",
"4416863", "Llanidloes",
"4412297", "Millom",
"442889", "Fivemiletown",
"441233", "Ashford\ \(Kent\)",
"441343", "Elgin",
"441790", "Spilsby",
"441971", "Scourie",
"441540", "Kingussie",
"441595", "Lerwick\,\ Foula\ \&\ Fair\ Isle",
"4413396", "Ballater",
"4415071", "Louth\/Alford\ \(Lincs\)\/Spilsby\ \(Horncastle\)",
"441745", "Rhyl",
"441253", "Blackpool",
"441428", "Haslemere",
"441556", "Castle\ Douglas",
"442871", "Londonderry",
"441348", "Fishguard",
"441864", "Abington\ \(Crawford\)",
"441361", "Duns",
"4413399", "Ballater",
"441720", "Isles\ of\ Scilly",
"441493", "Great\ Yarmouth",
"441989", "Ross\-on\-Wye",
"441639", "Neath",
"441388", "Bishop\ Auckland",
"441298", "Buxton",
"441433", "Hathersage",
"441223", "Cambridge",
"441949", "Whatton",
"441889", "Rugeley",
"441367", "Faringdon",
"4419755", "Alford\ \(Aberdeen\)",
"441526", "Martin",
"442877", "Limavady",
"441458", "Glastonbury",
"441785", "Stafford",
"441535", "Keighley",
"441750", "Selkirk",
"441859", "Harris",
"441677", "Bedale",
"441467", "Inverurie",
"441796", "Pitlochry",
"441358", "Ellon",
"441546", "Lochgilphead",
"4413881", "Bishop\ Auckland\/Stanhope\ \(Eastgate\)",
"441243", "Chichester",
"441333", "Peat\ Inn\ \(Leven\ \(Fife\)\)",
"441501", "Harthill",
"441780", "Stamford",
"441530", "Coalville",
"441929", "Wareham",
"4419641", "Hornsea\/Patrington",
"441488", "Hungerford",
"4418903", "Coldstream",
"442899", "Northern\ Ireland",
"4412299", "Millom",
"441283", "Burton\-on\-Trent",
"441590", "Lymington",
"441274", "Bradford",
"441740", "Sedgefield",
"441671", "Newton\ Stewart",
"441829", "Tarporley",
"441328", "Fakenham",
"441461", "Gretna",
"441959", "Westerham",
"4412296", "Barrow\-in\-Furness",
"441736", "Penzance",
"441586", "Campbeltown",
"441725", "Rockbourne",
"441362", "Dereham",
"4419750", "Alford\ \(Aberdeen\)\/Strathdon",
"441569", "Stonehaven",
"4419752", "Alford\ \(Aberdeen\)",
"441544", "Kington",
"441794", "Romsey",
"441603", "Norwich",
"441409", "Holsworthy",
"441584", "Ludlow",
"441573", "Kelso",
"441475", "Greenock",
"441276", "Camberley",
"4413873", "Langholm",
"441665", "Alnwick",
"441866", "Kilchrenan",
"441554", "Llanelli",
"4414234", "Boroughbridge",
"441502", "Lowestoft",
"441375", "Grays\ Thurrock",
"441470", "Isle\ of\ Skye\ \-\ Edinbane",
"441309", "Forres",
"4419757", "Strathdon",
"441778", "Bourne",
"441808", "Tomatin",
"441524", "Lancaster",
"4414238", "Harrogate",
"441908", "Milton\ Keynes",
"441462", "Hitchin",
"441672", "Marlborough",
"441270", "Crewe",
"441744", "St\ Helens",
"4412295", "Barrow\-in\-Furness",
"441594", "Lydney",
"441903", "Worthing",
"441769", "South\ Molton",
"441865", "Oxford",
"441376", "Braintree",
"4419644", "Patrington",
"442866", "Enniskillen",
"441262", "Bridlington",
"4417687", "Keswick",
"4419648", "Hornsea",
"441784", "Staines",
"441534", "Jersey",
"44116", "Leicester",
"441803", "Torquay",
"441773", "Ripley",
"441578", "Lauder",
"4419756", "Strathdon",
"4415074", "Alford\ \(Lincs\)",
"441872", "Truro",
"441702", "Southend\-on\-Sea",
"4419759", "Alford\ \(Aberdeen\)",
"4414373", "Clynderwen\ \(Clunderwen\)",
"441754", "Skegness",
"441275", "Clevedon",
"441972", "Glenborrodale",
"441476", "Grantham",
"4415078", "Alford\ \(Lincs\)",
"44287", "Northern\ Ireland",
"441666", "Malmesbury",
"441608", "Chipping\ Norton",
"4413395", "Aboyne",
"441209", "Redruth",
"441724", "Scunthorpe",
"441776", "Stranraer",
"441806", "Shetland",
"441562", "Kidderminster",
"441697", "Brampton",
"441947", "Whitby",
"441887", "Aberfeldy",
"441369", "Dunoon",
"442879", "Magherafelt",
"441841", "Newquay\ \(Padstow\)",
"441631", "Oban",
"441424", "Hastings",
"441600", "Monmouth",
"441234", "Bedford",
"441981", "Wormbridge",
"441344", "Bracknell",
"441570", "Lampeter",
"441384", "Dudley",
"441968", "Penicuik",
"4418905", "Ayton",
"441691", "Oswestry",
"441373", "Frome",
"441294", "Ardrossan",
"4418511", "Great\ Bernera\/Stornoway",
"441987", "Ebbsfleet",
"441637", "Newquay",
"441454", "Chipping\ Sodbury",
"4414379", "Haverfordwest",
"4419753", "Strathdon",
"441354", "Chatteris",
"441827", "Tamworth",
"441144", "Sheffield",
"441302", "Doncaster",
"441575", "Kirriemuir",
"442837", "Armagh",
"4418471", "Thurso\/Tongue",
"441484", "Huddersfield",
"441509", "Loughborough",
"441957", "Mid\ Yell",
"441473", "Ipswich",
"4414376", "Haverfordwest",
"442891", "Bangor\ \(Co\.\ Down\)",
"441663", "New\ Mills",
"441821", "Kinrossie",
"441444", "Haywards\ Heath",
"441857", "Sanday",
"441324", "Falkirk",
"441469", "Killingholme",
"441278", "Bridgwater",
"441951", "Colonsay",
"442897", "Saintfield",
"441931", "Shap",
"441900", "Workington",
"441284", "Bury\ St\ Edmunds",
"441681", "Isle\ of\ Mull\ \-\ Fionnphort",
"441394", "Felixstowe",
"441273", "Brighton",
"4414372", "Clynderwen\ \(Clunderwen\)",
"4414304", "North\ Cave",
"441997", "Strathpeffer",
"441647", "Moretonhampstead",
"441837", "Okehampton",
"441911", "Tyneside\/Durham\/Sunderland",
"441576", "Lockerbie",
"442827", "Ballymoney",
"4416865", "Newtown",
"4414370", "Haverfordwest\/Clynderwen\ \(Clunderwen\)",
"441687", "Mallaig",
"441937", "Wetherby",
"441606", "Northwich",
"441770", "Isle\ of\ Arran",
"441244", "Chester",
"441641", "Strathy",
"441334", "St\ Andrews",
"441668", "Bamburgh",
"4414308", "Market\ Weighton",
"441269", "Ammanford",
"4414341", "Bellingham\/Haltwhistle\/Hexham",
"4417683", "Appleby",
"441478", "Isle\ of\ Skye\ \-\ Portree",
"441917", "Sunderland",
"442821", "Martinstown",
"442868", "Kesh",
"441963", "Wincanton",
"442841", "Rostrevor",
"441224", "Aberdeen",
"441621", "Maldon",
"44114708", "Sheffield",
"441709", "Rotherham",
"441879", "Scarinish",
"4414377", "Haverfordwest",
"441805", "Torrington",
"442887", "Dungannon",
"441775", "Spalding",
"442847", "Northern\ Ireland",
"441202", "Bournemouth",
"441905", "Worcester",
"441651", "Oldmeldrum",
"441254", "Blackburn",
"441863", "Ardgay",
"442881", "Newtownstewart",
"4415395", "Grange\-over\-Sands",
"441494", "High\ Wycombe",};
my $timezones = {
               '' => [
                       'Europe/Guernsey',
                       'Europe/Isle_of_Man',
                       'Europe/Jersey',
                       'Europe/London'
                     ],
               '1' => [
                        'Europe/London'
                      ],
               '1481' => [
                           'Europe/Guernsey'
                         ],
               '1534' => [
                           'Europe/Jersey'
                         ],
               '1624' => [
                           'Europe/Isle_of_Man'
                         ],
               '2' => [
                        'Europe/London'
                      ],
               '3' => [
                        'Europe/Guernsey',
                        'Europe/Isle_of_Man',
                        'Europe/London'
                      ],
               '5' => [
                        'Europe/Guernsey',
                        'Europe/Isle_of_Man',
                        'Europe/London'
                      ],
               '70' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '71' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '72' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '73' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '74' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '75' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '760' => [
                          'Europe/Guernsey',
                          'Europe/Isle_of_Man',
                          'Europe/London'
                        ],
               '762' => [
                          'Europe/Guernsey',
                          'Europe/Isle_of_Man',
                          'Europe/London'
                        ],
               '763' => [
                          'Europe/Guernsey',
                          'Europe/Isle_of_Man',
                          'Europe/London'
                        ],
               '7640' => [
                           'Europe/Guernsey',
                           'Europe/Isle_of_Man',
                           'Europe/London'
                         ],
               '7641' => [
                           'Europe/Guernsey',
                           'Europe/Isle_of_Man',
                           'Europe/London'
                         ],
               '7643' => [
                           'Europe/Guernsey',
                           'Europe/Isle_of_Man',
                           'Europe/London'
                         ],
               '7644' => [
                           'Europe/Guernsey',
                           'Europe/Isle_of_Man',
                           'Europe/London'
                         ],
               '7646' => [
                           'Europe/Guernsey',
                           'Europe/Isle_of_Man',
                           'Europe/London'
                         ],
               '765' => [
                          'Europe/Guernsey',
                          'Europe/Isle_of_Man',
                          'Europe/London'
                        ],
               '766' => [
                          'Europe/Guernsey',
                          'Europe/Isle_of_Man',
                          'Europe/London'
                        ],
               '767' => [
                          'Europe/Guernsey',
                          'Europe/Isle_of_Man',
                          'Europe/London'
                        ],
               '768' => [
                          'Europe/Guernsey',
                          'Europe/Isle_of_Man',
                          'Europe/London'
                        ],
               '7693' => [
                           'Europe/Guernsey',
                           'Europe/Isle_of_Man',
                           'Europe/London'
                         ],
               '7699' => [
                           'Europe/Guernsey',
                           'Europe/Isle_of_Man',
                           'Europe/London'
                         ],
               '77' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '78' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '79' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '8' => [
                        'Europe/Guernsey',
                        'Europe/Isle_of_Man',
                        'Europe/London'
                      ],
               '9' => [
                        'Europe/Guernsey',
                        'Europe/Isle_of_Man',
                        'Europe/London'
                      ]
             };

    sub new {
      my $class = shift;
      my $number = shift;
      $number =~ s/(^\+44|\D)//g;
      my $self = bless({ country_code => '44', number => $number, formatters => $formatters, validators => $validators, timezones => $timezones, areanames => \%areanames}, $class);
      return $self if ($self->is_valid());
      $number =~ s/^(?:0|180020)//;
      $self = bless({ country_code => '44', number => $number, formatters => $formatters, validators => $validators, areanames => \%areanames}, $class);
      return $self->is_valid() ? $self : undef;
    }
1;