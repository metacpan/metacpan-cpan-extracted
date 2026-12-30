package Database::BI::Tutorial;

use strict;
use warnings;

our $VERSION = '0.028.1';

# ---------------------------------------------------------------------------
# The tutorial that the application shows at GET /tutorial.
#
# This is deliberately data, not a long HTML file.  A chapter is one feature,
# and adding a feature means adding one hash to @CHAPTERS.  The template
# (templates/web/en/tutorial.html.tt) knows how to show every field, so a new
# chapter needs no template change.
#
# To add a chapter:
#   1. Copy the shape of a chapter below.
#   2. Give it a unique id, a part, a title, a one-sentence lead and short
#      numbered steps.
#   3. List the GET page routes that it covers in routes => [ ... ].
#      t/tutorial.t fails when a GET page in lib/Database/BI.pm has no
#      chapter, so this list is a reminder that cannot be forgotten.
#   4. Use short sentences and common words.  The test also fails a lead,
#      step or tip that is longer than 25 words.
#
# A route that is not a page for readers (JSON for a panel, for example) goes
# in %EXEMPT_ROUTES with a reason, instead of getting a chapter.
# ---------------------------------------------------------------------------

my @INTRO = (
	'Database::BI shows data files as tables and charts in your web browser.',
	'It reads your files. It does not change them. Export writes a new file; it does not change the source.',
	'You do not need to know Perl or any other programming language to use this tutorial.',
	'This page uses the same words that you see on the screen.',
	'The data folder contains example files. You can use them to try the steps.',
	'A few chapters have a Walk through box: follow it on screen to learn a hard idea.',
	'New here? Read Open your first data file and A five-minute tour first. They take about ten minutes.',
	'The examples use three files in the data folder: sales, virginia_counties and store.',
	'A word in bold type or a button name, such as Apply, is shown on the screen exactly as written.',
	'You cannot break your data. Nothing here changes your files, so try things and click Home to start again.',
	'The chapters under For maintainers are for the person who installs the program. You can skip them.',
	'If a word is new to you, look it up in the Glossary at the end of this page.',
);

my @CHAPTERS = (

	# ---------------------------------------------------------------
	# First steps
	# ---------------------------------------------------------------
	{
		id    => 'open-file',
		part  => 'First steps',
		title => 'Open your first data file',
		lead  => 'The home page shows the data files that the program can read.',
		steps => [
			'The program must be running first. If someone else set it up, ask them for its address. It is usually http://localhost:3000.',
			'If you run it yourself, type script/database-bi in a terminal, in the program folder. Leave that window open.',
			'Open the address in your web browser, for example Firefox or Chrome. Type it in the address bar at the top.',
			'Find a file card. The card shows the name of a data file.',
			'Click the card. The file opens as a table: a grid of rows and columns, like a spreadsheet.',
			'You can also drop a file from your computer onto the page. The program opens it at once.',
		],
		tip   => 'The program reads CSV, TSV, PSV, XLSX, XML, JSON, SQLite and Berkeley DB files, including AmberDB tables. Any of them may be gzipped, such as shop.csv.gz. Start with a CSV file if you can. If no cards appear, the data folder is empty: drop a file on the page. An Excel file with several sheets shows one card for each sheet.',
		try   => { href => '/', label => 'Open the home page' },
		routes => [ '/' ],
	},
	{
		id    => 'five-minute-tour',
		part  => 'First steps',
		title => 'A five-minute tour',
		lead  => 'This tour touches the main ideas once: a table, a filter, a chart and a saved page.',
		steps => [],
		walkthrough => {
			title => 'Walk through: from a table to a chart',
			intro => 'This example uses the sales table in the data folder. Start on the home page.',
			steps => [
				{ do => 'Click the sales card.', see => 'A table opens with the columns id, product, region, sales_rep, amount and sale_date.' },
				{ do => 'Click the heading amount.', see => 'The rows are sorted by amount. Click it again to reverse the order.' },
				{ do => 'In the filter row, choose region, then equals, then type North. Click Apply filter.', see => 'Only the North rows stay. A small label names the filter above the table.' },
				{ do => 'Click the x on that label.', see => 'The filter is gone and every row is back. A filter never changes the file.' },
				{ do => 'Click Bar chart..., choose region for Category and amount for Value, then click Plot.', see => 'A bar chart shows the total amount for each region.' },
				{ do => 'Click the sales step in the breadcrumb above the chart.', see => 'You are back at the table. The breadcrumb is always the way back.' },
			],
			result => 'You sorted, filtered and charted a file without changing it. Other chapters show each step in more detail.',
		},
		tip   => 'If you get lost, click Home at the top of any page. Your files are never changed, so you cannot lose anything.',
		routes => [],
	
		part  => 'First steps',
		title => 'Find your way around',
		lead  => 'Every page shows where you are and how you got there.',
		steps => [
			'The links at the top of every page are Home, Canvases, Catalog, Open file..., Preferences and Tutorial.',
			'The Help link beside Tutorial opens the chapter for the page that you are on. F1 does the same.',
			'Below the title, the breadcrumb lists each page between Home and this one. Click a step to go back to it.',
			'Each step is named after what it shows, for example Bar chart: amount by region.',
			'A chart, pivot, statistics or insights page shows a Drawn from: strip under the breadcrumb.',
			'The strip lists the filters, the time range and the other changes that the page uses.',
			'Click Change... in the strip to go back to the page that they came from and change them.',
			'If an address is wrong, you see Page not found. Click Go to Home or Open a file.',
		],
		tip   => 'A chart opened from a chart keeps the whole trail, so you can always find the table that you started from.',
		routes => [],
	},
	{
		id    => 'other-files',
		part  => 'First steps',
		title => 'Open a file from another place',
		lead  => 'You are not limited to the files in the data folder.',
		steps => [
			'Open the home page and click Browse your files. Click folders to move down. Click Up to move back.',
			'Click a data file in the list to open it.',
			'To use a full path, type it in the box that shows /path/to/file.csv and click Open.',
			'To open a file from your computer, drop it on the page. The program keeps a copy in a temporary folder.',
			'A database file can hold more than one table. The program shows the table list first. Click one table.',
			'To see a file as soon as the program starts, name it when you start the program: script/database-bi data/store.db.',
			'The home address then shows that file. Click Home in the breadcrumb to see the usual list.',
			'You can name only one file this way. To bring files together, open one and use Merge or Combine.',
			'A JSON Lines file, ending .jsonl or .ndjson, has one JSON object on each line. Each line is one row.',
			'Set json_flatten in the settings to show a nested object as columns such as address.city.',
			'To open several files as one table, tick them in the list. Use Select all for a whole folder, or hold Shift to tick a range.',
			'Click Combine selected. The rows of each file are stacked in one table.',
			'The last column, source_file, names the file each row came from.',
		],
		tip   => 'A folder of reports in the same format, such as a DMARC archive, needs only Select all and Combine selected.',
		routes => [ '/browse', '/open', '/tables' ],
	},
	{
		id    => 'remote-file',
		part  => 'First steps',
		title => 'Open a file on another computer',
		lead  => 'You can open a data file on a remote server without copying it first.',
		steps => [
			'In the path box, type /../hostname/folder/file.csv where hostname is the server name.',
			'To connect as a specific user, type /../user@hostname/folder/file.csv instead.',
			'You can also write it as hostname:/folder/file.csv, or user@hostname:/folder/file.csv. This works on Linux and Mac, not on Windows.',
			'If hostname is this computer, such as localhost, the program opens the file here.',
			'Click Open. The program downloads the file over SSH and shows it as a table.',
			'The remote path also works in the Merge data panel and the column selector.',
			'Files with unusual extensions such as .log are read and detected automatically.',
		],
		tip   => 'The remote host must run an SSH server. The program connects with SFTP and does not ask for a password here.',
		routes => [ '/open' ],
	},
	{
		id    => 'web-table',
		part  => 'First steps',
		title => 'Import a table from a web page',
		lead  => 'Some web pages contain data tables. You can open one without saving it.',
		steps => [
			'On the home page, find Import from a web page.',
			'Paste the address of the page into the box.',
			'If the page has more than one table, type its number. The first table is 0.',
			'Click Import. The table opens in the program.',
		],
		tip   => 'The import reads the page each time. If the page changes, open it again.',
		routes => [ '/import' ],
	},

	# ---------------------------------------------------------------
	# Work with a table
	# ---------------------------------------------------------------
	{
		id    => 'read-table',
		part  => 'Work with a table',
		title => 'Read and move around a table',
		lead  => 'A table has rows and columns. A row is one record. A column is one kind of value.',
		steps => [
			'Click a column heading to sort by that column. Click it again to reverse the order.',
			'When the table has more than one page, sorting goes back to page 1. The whole table is sorted, not only the page you see.',
			'Drag a column heading to move that column to a new place.',
			'A long table shows 200 rows at a time. Use Prev and Next below the table to see more rows.',
			'Beside them, the page says where you are, for example Page 2 of 7.',
			'Choose 25, 50, 100, 200 or All in Rows per page to change how many rows each page shows.',
			'The first row you were looking at stays on screen. All puts every row on one page, which can be slow for a big file.',
			'The number you choose stays when you merge or combine more data.',
			'To change the number for every table, use the Preferences page.',
			'Click Totals to add a row of sums at the bottom.',
			'Click the box at the start of a row to select it. Click Delete selected to remove it from the view.',
		],
		tip   => 'The program remembers your sort order and column order in this browser. Delete selected only changes the view, not the file.',
		routes => [ '/view/:table' ],
	},
	{
		id    => 'filter',
		part  => 'Work with a table',
		title => 'Keep only the rows you need',
		lead  => 'A filter hides rows that do not match a rule.',
		steps => [
			'Find the filter row below the toolbar.',
			'Choose a column. The comparison options change to match the column type.',
			'For a date column a date picker appears. For a number column a number box appears. For text, type a value.',
			'To keep rows between two dates, choose Date range and pick a start and an end date.',
			'For a number column, such as a year, choose between and type the lowest and highest value.',
			'The two values can be in either order.',
			'To keep just a recent window instead, pick a Time range such as the last 30 days.',
			'Time range is shown only when the table has a date or time column.',
			'Choose the column that window applies to, then click Apply range.',
			'Today and the other windows follow the time zone the maintainer set, if there is one.',
			'Old data? Under Anchored to the data, choose First decade or Last year in the data. They count from the first or last day in the column.',
			'These add two ordinary date filters. Remove them with the labels above the table.',
			'Press Enter or click Apply filter.',
			'Each active filter is shown as a small label in the toolbar. Click the x on a label to remove it.',
			'For more rules, click Merge / Filter... and use the Filter results section.',
			'To compare two columns, use Delta... instead. It is explained in its own chapter.',
			'A link whose filter names a column the table does not have shows an error that lists the columns.',
		],
		tip   => 'A filter does not change your file. It only changes what you see and what you export. A time range is worked out from today every time.',
		routes => [ '/view/:table' ],
	},
	{
		id    => 'dedup',
		part  => 'Work with a table',
		title => 'Hide duplicate rows',
		lead  => 'A duplicate row is exactly the same as another row in every column.',
		steps => [
			'Click Hide duplicates in the toolbar.',
			'The table now shows one copy of each row.',
			'Click Show duplicates to see every row again.',
		],
		tip   => 'Export uses the same rows that you see. Check this button before you export. Charts, the pivot table and the statistics also use one copy of each row.',
		routes => [],
	},
	{
		id    => 'join',
		part  => 'Work with a table',
		title => 'Merge: add columns from another table',
		lead  => 'A merge joins two tables by a value that both tables share. A customer number is one example.',
		steps => [
			'Open the main table.',
			'Click Merge / Filter...',
			'Choose the second table. You can also type its path.',
			'Choose the column in the main table and the matching column in the second table. These two columns are the key: they hold the same values, such as a customer number.',
			'Choose which rows to keep. The option Keep all rows from the left table is a safe first choice.',
			'Click Apply.',
		],
		tip   => 'A merge can make the table much wider. Start with a second table that has only a few columns.',
		walkthrough => {
			title => 'Walk through: add customer names to sales',
			intro => 'This example merges the sales and customer tables inside the store database.',
			steps => [
				{ do => 'On the home page, click store.', see => 'The schema page lists customer, product and sales.' },
				{ do => 'Click sales. The table opens with four rows.', see => 'The rows show four sales, each with a customer_id from 1 to 3.' },
				{ do => 'Click Merge / Filter...', see => 'The panel asks for a table, two columns and a row rule.' },
				{ do => 'Under Table from the data directory, choose store / customer.', see => 'The matching column list fills with id, name and email.' },
				{ do => 'Choose customer_id for the left key and id for the right key.', see => 'The panel describes a match from customer_id to id.' },
				{ do => 'Choose Keep all rows from the left table and click Apply.', see => 'The result has four rows and new name and email columns.' },
			],
			result => 'Alice Smith appears twice; Bob Jones and Carol White appear once, so every sale now names its customer.',
		},
		routes => [ '/join' ],
	},
	{
		id    => 'combine',
		part  => 'Work with a table',
		title => 'Put one file under another',
		lead  => 'Combine stacks the rows of a second file under the rows of the first file.',
		steps => [
			'Open the first table.',
			'Click Combine data...',
			'Choose the second table or type its path.',
			'Click Combine.',
			'To combine many files at once, tick them in Browse your files and click Combine selected.',
			'A source_file column then names the file each row came from.',
			'You can merge a table and then combine another, in either order. The table keeps both, and so do its charts.',
		],
		tip   => 'The files do not need the same columns. A missing value is left blank.',
		routes => [ '/combine' ],
	},
	{
		id    => 'delta',
		part  => 'Work with a table',
		title => 'Keep only the rows where two columns differ',
		lead  => 'Delta removes every row where two columns are identical.',
		steps => [
			'Open the table.',
			'Click Delta..., to the right of Combine data.',
			'Choose the first column and the second column.',
			'Click Apply. Only the rows where the two columns hold different values are left.',
			'To see all the rows again, remove the filter chip above the table.',
		],
		tip   => 'Identical means the same text. Ann and ann differ, and so do 10 and 10.0. Two empty cells are identical, so that row is removed.',
		routes => [ '/open' ],
	},
	{
		id    => 'calc',
		part  => 'Work with a table',
		title => 'Make a new column with a calculation',
		lead  => 'A calculated column is a new column made from a formula.',
		steps => [
			'Open the table and click Calc fields...',
			'Type a name for the new column, for example margin.',
			'Type the formula, for example revenue - cost. Use the column names that you see in the table, spelled the same way.',
			'You can use + - * / and brackets. If the formula has a mistake, the panel says so and nothing is added.',
			'Click Save & apply. The new column appears in the table.',
		],
		tip   => 'The program remembers the field for this data file. It is applied the next time you open the file.',
		walkthrough => {
			title => 'Walk through: add a tax column',
			intro => 'This example adds a column to the sales table.',
			steps => [
				{ do => 'Open the sales table and click Calc fields...', see => 'The panel asks for a column name and an expression.' },
				{ do => 'Type tax_amount in the Column name box.', see => 'The name is ready for the new column.' },
				{ do => 'Type amount * 1.2 in the Expression box.', see => 'The formula uses the amount column that is already in the table.' },
				{ do => 'Click Save & apply.', see => 'A tax_amount column appears at the right of the table.' },
				{ do => 'Use tax_amount in a chart or pivot table.', see => 'The chart sums the calculated values like any other number column.' },
			],
			result => 'The calculation is saved for this data file, so tax_amount is there the next time you open sales.',
		},
		routes => [],
	},
	{
		id    => 'cross-row',
		part  => 'Work with a table',
		title => 'Add a running total or a moving average',
		lead  => 'A cross-row column is worked out from the rows around each row, not from the row alone.',
		steps => [
			'Open the table and click Cross-row...',
			'Choose the number column to read, for example amount.',
			'Choose what to work out, for example Running total.',
			'Choose the column that says which order to read the rows in, for example the date.',
			'Type a name for the new column and click Add column.',
		],
		tip   => 'The new column is in the table and in every chart list. The Cross-row chip removes it. Restart for each makes each group start again from zero.',
		walkthrough => {
			title => 'Walk through: a running total per region',
			intro => 'This example adds a running total to the sales table.',
			steps => [
				{ do => 'Open the sales table and click Cross-row...', see => 'The panel asks for a number column, a function and a name.' },
				{ do => 'Choose amount as the number column.', see => 'The new column will add up the amounts.' },
				{ do => 'Choose Running total, and id as the column to read rows in order of.', see => 'A running total needs an order, so the order box is required.' },
				{ do => 'Type running_amount as the name and click Add column.', see => 'The table gains a running_amount column and a Cross-row chip.' },
				{ do => 'Choose region under Restart for each and add a second column.', see => 'Each region now starts again from its own first row.' },
				{ do => 'Click Bar chart... and pick running_amount as the value.', see => 'A chart reads the new column like any other number column.' },
			],
			result => 'A running total is a column of the view, so the table, the charts and the export all show the same numbers.',
		},
		routes => [],
	},
	{
		id    => 'groups',
		part  => 'Work with a table',
		title => 'Group values into your own labels',
		lead  => 'A group gives several values one shared name.',
		steps => [
			'Click Group values...',
			'Choose the source column.',
			'Click Add group. Type a label, for example Northern.',
			'Type the values for this group, one on each line. Click Save group.',
			'The table gains a column named after the source column, for example region_group. Use it in a chart or pivot table.',
		],
		tip   => 'A value that is not in a group becomes (other).',
		routes => [],
	},
	{
		id    => 'dates',
		part  => 'Work with a table',
		title => 'Tell the program how your dates look',
		lead  => 'Dates can be written in many ways. The program needs to know which way your file uses.',
		steps => [
			'Click Date format...',
			'Choose the date column.',
			'Choose the format that matches your data, for example D/M/YYYY.',
			'If the column also holds a time, set Clock time. Then hour() and time buckets work.',
			'Click Save & apply.',
		],
		tip   => 'After you set the format, This year, This quarter and This month work in the date panel.',
		routes => [],
	},
	{
		id    => 'lookups',
		part  => 'Work with a table',
		title => 'Lookups: add columns from a saved file',
		lead  => 'A lookup adds columns from a second file, matched on one value, such as a region to its manager.',
		steps => [
			'Put the second file in the data folder.',
			'Open the table and click Lookups...',
			'Type a name, then choose the Lookup file.',
			'Choose its Key in that file, and the Match column here that holds the same values.',
			'Pick the Columns to add, or pick none to add them all. Type a Default for values the file does not have.',
			'Click Save & apply.',
		],
		tip   => 'Click Skip in this view to see one view without a lookup. It stays saved for the others. If its file is removed, its columns are empty and the page says why.',
		routes => [],
	},
	{
		id    => 'extract',
		part  => 'Work with a table',
		title => 'Split a column into new columns',
		lead  => 'An extraction pulls parts out of a text column with a pattern, such as the domain of an email address.',
		steps => [
			'Open the table and click Extract fields...',
			'Type a name and choose the column.',
			'Type a pattern. Each named part, written (?<name>...), becomes a column.',
			'For example, @(?<domain>[\\w.-]+) makes a domain column from an email address.',
			'Click Save & apply.',
		],
		tip   => 'A row that the pattern does not match shows (unparseable), so you can count those rows.',
		routes => [],
	},
	{
		id    => 'folder',
		part  => 'Work with a table',
		title => 'Browse records in folders',
		lead  => 'Folder view groups rows by the first letters of a code column.',
		steps => [
			'Click Folder view...',
			'Choose the code column. Order numbers such as A10 and B3 are a good example.',
			'Click Open.',
			'Click a folder to see the rows in it.',
		],
		tip   => 'Folder view is a fast way to find a record when you know the start of its code.',
		routes => [ '/folder' ],
	},

	# ---------------------------------------------------------------
	# Charts and summaries
	# ---------------------------------------------------------------
	{
		id    => 'first-chart',
		part  => 'Charts and summaries',
		title => 'Make your first chart',
		lead  => 'A chart shows a pattern that is hard to see in a long table.',
		steps => [
			'Open a table.',
			'Click a chart button in the toolbar. Bar chart... is a good first choice.',
			'Choose a category column and a number column.',
			'Click Plot.',
			'Use Export SVG, Export PNG or Export PDF to save the chart. Use Copy link to share the page.',
			'Chrome and Edge ask where to save. Choose the folder and type the file name you want, then click Save.',
		],
		tip   => 'If the chart is empty, check that you chose a number column for the value.',
		routes => [],
	},
	{
		id    => 'chart-types',
		part  => 'Charts and summaries',
		title => 'Choose the right chart',
		lead  => 'Each chart answers a different question. This table can help you choose.',
		steps => [],
		table => {
			caption => 'Chart types and what they are good for',
			head    => [ 'Chart', 'Good for', 'What to choose' ],
			rows    => [
				[ 'Line chart',      'A value over time',                  'A date or number for X, and a number for Y' ],
				[ 'Pie chart',       'Parts of one whole',                 'A category and a number, with few categories' ],
				[ 'Heatmap',         'Two groups compared by colour',      'Two category columns, and a count or sum' ],
				[ 'Bar chart',       'Sizes of different groups',          'A category and a number' ],
				[ 'Stacked bar chart', 'Groups and their parts',           'A category, a segment, and a number' ],
				[ 'Scatter plot',    'A link between two numbers',         'Two number columns' ],
				[ 'Combo chart',     'A bar value and a line value together', 'X, a bar number, and a line number' ],
				[ 'Treemap',         'Big and small groups in boxes',      'A category and an optional number' ],
				[ 'Histogram',       'How numbers are spread out',         'A number column and a bin count' ],
				[ 'Map',             'Where the rows are in the world',    'Latitude and longitude, or a place column' ],
				[ 'Word cloud',      'Which words a text column repeats',  'A text column' ],
			],
		},
		tip   => 'A bar chart is a good first choice for most data.',
		routes => [],
	},
	{
		id    => 'time-bucket',
		part  => 'Charts and summaries',
		title => 'Group by hour, day, month or decade',
		lead  => 'A time bucket turns a column of dates into one group per hour, day, month, year, decade or century.',
		steps => [
			'Open a table and click a chart button, for example Bar chart...',
			'Choose the date or timestamp column for the category or X axis.',
			'Set Time bucket to the period you want, such as 1 hour, 1 month, 1 decade or 1 century.',
			'Click Plot.',
			'A column that holds only a year, such as 1887, works too. Choose 1 year, 1 decade or 1 century. The bucket 1880-01-01 is the decade from 1880 to 1889.',
			'A time that ends in Z or an offset, such as +01:00, lands in the day and hour of the time zone that was set.',
		],
		tip   => 'The bucket is a new column, so the chart still has the original timestamp beside it. Use the pivot table to bucket a row group the same way.',
		routes => [],
	},
	{
		id    => 'line-chart',
		part  => 'Charts and summaries',
		title => 'Line chart',
		chart => 1,
		lead  => 'A line chart shows how a number changes along a series, often over time.',
		steps => [
			'Open the table and click Line graph...',
			'Choose the X axis. A date column or a number column works well.',
			'Choose the Y axis. This must be a number column.',
			'Optional: choose Lines by to draw one line for each value of a column, such as one per region.',
			'For a total per period, set Time bucket and then set Aggregate to Sum.',
			'Click Plot.',
			'Tick Min, Avg or Max above the chart to draw a line at that value.',
			'Tick Trend to draw the straight line closest to the points. It shows whether the numbers go up or down overall.',
			'Next to Trend, per point is how much the line rises from one point to the next. R squared near 1 means the points lie close to the line.',
			'Drag across part of the chart to zoom in. The lines are worked out again for the points you can see.',
		],
		tip   => 'Use Copy link to share the chart. Use Export SVG, Export PNG or Export PDF to save the picture.',
		routes => [ '/graph', '/line' ],
	},
	{
		id    => 'pie-chart',
		part  => 'Charts and summaries',
		title => 'Pie chart',
		chart => 1,
		lead  => 'A pie chart shows the parts of one whole.',
		steps => [
			'Open the table and click Pie chart...',
			'Choose the column for Slice by. This gives the slices.',
			'Choose Value. Count (rows) counts each row; a number column sums its values.',
			'Set Top N slices if you want only the largest slices. The rest become Other.',
			'Click Plot.',
		],
		tip   => 'Click a slice to open the matching rows in the table.',
		walkthrough => {
			title => 'Walk through: population share by region',
			intro => 'This example uses the virginia_counties table in the data folder.',
			steps => [
				{ do => 'Open the virginia_counties table and click Pie chart...', see => 'The pie panel opens.' },
				{ do => 'Choose region for Slice by.', see => 'Seven regions will become slices.' },
				{ do => 'Choose population for Value.', see => 'Each slice will show the total population for that region.' },
				{ do => 'Click Plot.', see => 'A pie chart appears. Northern Virginia is the largest slice.' },
			],
			result => 'Northern Virginia holds the most people. Its slice is larger than all Southside and Southwest counties combined.',
		},
		try    => { href => '/pie?l=table:virginia_counties&cat=region&val=population', label => 'Try population by region' },
		routes => [ '/pie' ],
	},
	{
		id    => 'heatmap-chart',
		part  => 'Charts and summaries',
		title => 'Heatmap',
		chart => 1,
		lead  => 'A heatmap compares two groups with colour.',
		steps => [
			'Open the table and click Heatmap...',
			'Choose X axis (columns).',
			'Choose Y axis (rows).',
			'Leave Value on Count (rows), or choose a number column to sum.',
			'Click Plot.',
		],
		tip   => 'A darker colour means a larger count or sum.',
		routes => [ '/heatmap' ],
	},
	{
		id    => 'bar-chart',
		part  => 'Charts and summaries',
		title => 'Bar chart',
		chart => 1,
		lead  => 'A bar chart compares the sizes of different groups.',
		steps => [
			'Open the table and click Bar chart...',
			'Choose Category (bars).',
			'Leave Value on Count (rows), or choose a number column to sum.',
			'Use Sort bars and Orientation if you want a different order or direction.',
			'Click Plot.',
		],
		tip   => 'A bar chart is a good first choice for most data.',
		walkthrough => {
			title => 'Walk through: top Virginia counties by population',
			intro => 'This example uses the virginia_counties table in the data folder.',
			steps => [
				{ do => 'Open the virginia_counties table and click Bar chart...', see => 'The bar panel opens.' },
				{ do => 'Choose county for Category.', see => 'There are 95 counties. Set a limit in the next step.' },
				{ do => 'Choose population for Value. Set Top N to 10 and Sort to By value.', see => 'The form is ready.' },
				{ do => 'Click Plot.', see => 'Ten bars appear. Fairfax County stands far above the rest.' },
			],
			result => 'The ten most populous counties appear, sorted largest first. Fairfax County has more people than the bottom 30 counties together.',
		},
		try    => { href => '/bar?l=table:virginia_counties&cat=county&val=population&sort=value&topn=10', label => 'Try top 10 counties by population' },
		routes => [ '/bar' ],
	},
	{
		id    => 'stacked-chart',
		part  => 'Charts and summaries',
		title => 'Stacked bar chart',
		chart => 1,
		lead  => 'A stacked bar chart shows groups and their parts.',
		steps => [
			'Open the table and click Stacked bar...',
			'Choose Category (X axis).',
			'Choose Segment (series). This gives the parts of each bar.',
			'Leave Value on Count (rows), or choose a number column to sum.',
			'Click Plot.',
		],
		tip   => 'Click a part of the legend to hide or show that segment.',
		routes => [ '/stacked' ],
	},
	{
		id    => 'scatter-chart',
		part  => 'Charts and summaries',
		title => 'Scatter plot',
		chart => 1,
		lead  => 'A scatter plot shows a link between two numbers.',
		steps => [
			'Open the table and click Scatter...',
			'Choose X axis (horizontal, numeric).',
			'Choose Y axis (vertical, numeric).',
			'Optional: choose Colour by to colour the points by a group. Use Bubble size to size them by a number.',
			'Click Plot.',
		],
		tip   => 'If a column is not numeric, it does not appear in the axis lists. A scatter card on a canvas keeps its colours and bubbles. In Add current view, choose Scatter chart to set Colour by and Bubble size there too.',
		walkthrough => {
			title => 'Walk through: county location and size',
			intro => 'This example uses the virginia_counties table in the data folder.',
			steps => [
				{ do => 'Open the virginia_counties table and click Scatter...', see => 'The scatter panel opens.' },
				{ do => 'Choose lon for X axis and lat for Y axis.', see => 'Each dot will sit at its map position.' },
				{ do => 'Choose region for Colour by.', see => 'Each region gets its own colour.' },
				{ do => 'Choose population for Bubble size. Click Plot.', see => 'Northern Virginia circles are much bigger than the rest.' },
			],
			result => 'The chart mirrors Virginia shape. Large bubbles in the northeast show the high-population Northern Virginia counties.',
		},
		try    => { href => '/scatter?l=table:virginia_counties&x=lon&y=lat&series=region&size=population', label => 'Try Virginia counties scatter plot' },
		routes => [ '/scatter' ],
	},
	{
		id    => 'combo-chart',
		part  => 'Charts and summaries',
		title => 'Combo chart',
		chart => 1,
		lead  => 'A combo chart puts a bar value and a line value on the same X axis.',
		steps => [
			'Open the table and click Combo chart...',
			'Choose X axis.',
			'Choose Bar column (numeric).',
			'Choose Line column (numeric).',
			'Optional: choose a scheme in Colours. The bars take its first colour and the line its second.',
			'Click Plot.',
		],
		tip   => 'Use a combo chart when two numbers are measured in different units. A combo card on a canvas keeps its colours.',
		routes => [ '/combo' ],
	},
	{
		id    => 'treemap-chart',
		part  => 'Charts and summaries',
		title => 'Treemap',
		chart => 1,
		lead  => 'A treemap shows big and small groups as boxes.',
		steps => [
			'Open the table and click Treemap...',
			'Choose Category column.',
			'Leave Value (tile size) on Count (rows), or choose a number column to sum.',
			'Set Top N tiles if you want only the largest groups.',
			'Optional: choose Colour by to shade each tile by another number, such as a margin.',
			'Colour from says how that number is worked out for each tile. Average is the default.',
			'Colour scale picks the colours, from light for low values to dark for high ones.',
			'Click Plot.',
		],
		tip   => 'A treemap is useful when one level has many groups. Size and colour can show two numbers at once: size for sales, colour for margin. A treemap card on a canvas keeps its colours.',
		routes => [ '/treemap' ],
	},
	{
		id    => 'histogram-chart',
		part  => 'Charts and summaries',
		title => 'Histogram',
		chart => 1,
		lead  => 'A histogram shows how numbers are spread out.',
		steps => [
			'Open the table and click Histogram...',
			'Choose Numeric column.',
			'Set Number of bins. More bins show more detail.',
			'Optional: choose Bar colour to fill the bars with the first colour of a scheme.',
			'Click Plot.',
		],
		tip   => 'A histogram works best with a number column that has many different values.',
		routes => [ '/histogram' ],
	},
	{
		id    => 'map-chart',
		part  => 'Charts and summaries',
		title => 'Map',
		chart => 1,
		lead  => 'A map shows where the rows are in the world.',
		steps => [
			'Open the table and click Map...',
			'Keep Coordinate columns, then choose the latitude and longitude columns.',
			'If your table has places instead, choose Place-name column and pick that column.',
			'If the place is split over two columns, such as an address and its country, choose the second one under Followed by. The map then looks up "Brezje 8, Cerknica, Slovenia".',
			'If the places need more to be found, type it in Add to each place. With Virginia, USA, the county Accomack is looked up as "Accomack, Virginia, USA".',
			'Tick Remember columns. Next time, the panel chooses the same columns for this table, and fills in Add to each place. Click Forget remembered columns to stop this.',
			'Click Open map.',
			'Click a marker to see the rows at that place.',
			'If some rows could not be plotted, the map says how many, and why.',
			'Click Show the rows that were not plotted in the table to see them all.',
			'Or click List the places that were not plotted to see each place.',
			'Click the number of rows beside a place to see those rows in the table.',
			'For colours, outlines and heat, see the next chapter, Map: colours, outlines and shading.',
		],
		tip   => 'Rows at one place become one marker. A place the program does not know is looked up on OpenStreetMap, which can take a while. Every place found is kept, so the next map of it opens at once.',
		walkthrough => {
			title => 'Walk through: Virginia counties on a map',
			intro => 'This example uses the virginia_counties table in the data folder.',
			steps => [
				{ do => 'Open the virginia_counties table and click Map...', see => 'The map panel opens.' },
				{ do => 'Keep Coordinate columns. Choose lat for Latitude and lon for Longitude.', see => 'The form shows lat and lon selected.' },
				{ do => 'Click Open map.', see => 'A map appears with 95 markers, one for each Virginia county.' },
				{ do => 'Click any marker.', see => 'A popup shows the county name, population and region.' },
			],
			result => 'All 95 Virginia counties appear as markers. Markers near one another cluster at low zoom.',
		},
		try    => { href => '/map?l=table:virginia_counties&lat=lat&lon=lon', label => 'Try the Virginia counties map' },
		routes => [ '/map' ],
	},
	{
		id    => 'map-advanced',
		part  => 'Charts and summaries',
		title => 'Map: colours, outlines and shading',
		lead  => 'A map can colour its markers, outline counties and states, and shade each outline by a total.',
		steps => [
			'Open the table and click Map..., then choose the place or coordinate columns as in the Map chapter.',
			'Tick Heatmap layer to colour the busy areas. Choose a Heat weight column to make some rows count for more.',
			'Type an Initial zoom from 0 to 19 to start closer in. Leave it empty to fit every marker.',
			'Choose Counties for Show boundaries to outline the county each marker is in. A checkbox on the map hides the outlines again.',
			'The list also has countries, states or provinces, cities, towns and neighbourhoods. Choose States, provinces or regions for a map of Canada or India.',
			'OpenStreetMap has many small places only as a point. A marker there has no outline, and the list under the map names it.',
			'With the boundaries on, choose a column for Colour shade. Each outline is filled in a shade of one colour, darker for a larger total.',
			'With coloured markers too, each outline is shaded in its own markers\' colour. Type a Shade colour to use one colour for them all.',
			'Under the map, a list names each outline that holds more than one marker. Click its number of rows to see them in the table.',
			'Two places in one outline can mean a name was looked up wrongly. Add to each place, or coordinate columns, make a lookup surer.',
			'To colour the markers, choose Colour by column, then click Add rule. The first rule that matches gives the colour.',
			'Type a Default colour for the markers that match no rule.',
			'Click Open map.',
		],
		tip   => 'What the rows share is shown once, and the rest is a short table. A place with many rows shows the first ten, with a link to them all. The scale bar and the key change as you zoom. The key lists only the colours you can see. To size each marker by a number, add &size= and a column name to the map address. To give each category its own colour and a legend, add &series= and a column name instead. A place the local data does not know is looked up on OpenStreetMap. The map opens at once with the places already known. A bar shows each new place as it is looked up. Click Cancel to stop and see the map with the places found so far. Every place found is kept, so the next map of it opens at once. County outlines come from OpenStreetMap too. It is sent each marker\'s position, rounded to about 100 metres. In India the outlines are districts, and in Spain provinces. Add &heat=1&weight= and a column name to colour each outline by its total, from green for the least to red for the most. A key in the corner of the map shows the totals each colour covers.',
		routes => [],
	},
	{
		id    => 'wordcloud-chart',
		part  => 'Charts and summaries',
		title => 'Word cloud',
		chart => 1,
		lead  => 'A word cloud shows which words a text column repeats most.',
		steps => [
			'Open the table and click Word cloud...',
			'Choose Text column. This column holds words, such as a product name or a note.',
			'Set Words to show to the number of different words you want.',
			'Set Shortest word to hide very short words such as "at".',
			'Click Draw cloud.',
			'To keep the cloud on a saved canvas, open the canvas and click Add current view, then choose Word cloud.',
			'On a canvas, click a word to filter every other card to the rows that contain it.',
		],
		tip   => 'The biggest word appears in the most rows. Click a word to open the rows that contain it, or to cross-filter the canvas around it.',
		try    => { href => '/wordcloud?l=table:sales&col=product', label => 'Try a word cloud of the sales table' },
		routes => [ '/wordcloud' ],
	},
	{
		id    => 'pivot',
		part  => 'Charts and summaries',
		title => 'Summarise with a pivot table',
		lead  => 'A pivot table puts one group down the side and another group across the top. Each cell is a summary.',
		steps => [
			'Click Pivot table...',
			'Add a row group. For example, choose region.',
			'Add a measure. For example, choose Sum of amount.',
			'The measure can also be Median, Std dev, First, Last, Range or a percentile.',
			'Set Time bucket to group a row group by hour, day, month or year.',
			'Click Build pivot.',
			'Click Show subtotals and grand total if you want totals.',
			'A pivot with many rows is shown a page at a time. Rows per page below it changes how many, as on a table.',
		],
		tip   => 'Start with one row group and one measure. Add more only when you need them.',
		walkthrough => {
			title => 'Walk through: sales by region and product',
			intro => 'This example uses the sales table in the data folder.',
			steps => [
				{ do => 'Open the sales table and click Pivot table...', see => 'The panel opens with one empty row group and one measure.' },
				{ do => 'In the first row group, choose region.', see => 'region becomes the group down the side.' },
				{ do => 'Click Add column and choose product.', see => 'Each product will become a column across the top.' },
				{ do => 'In the measure row, choose amount and keep Sum.', see => 'The measure is called amount_sum unless you type another alias.' },
				{ do => 'Tick Show subtotals and grand total, then click Build pivot.', see => 'The pivot shows a total for each region and one grand total.' },
			],
			result => 'Regions run down the side, products run across the top, and each cell holds the sum of amount.',
		},
		routes => [ '/pivot' ],
	},
	{
		id    => 'stats',
		part  => 'Charts and summaries',
		title => 'See statistics for each column',
		lead  => 'Statistics give you a quick summary of every column.',
		steps => [
			'Open a table and click Column stats.',
			'Read one row for each column.',
			'Rows is the number of rows. Non-null is the number of cells with a value. Null is the number of blank cells.',
			'Distinct is the number of different values.',
			'For a number column you also see Min, Max, Range, Mean, Median, Std dev and a percentile.',
			'Mean is the average. Median is the middle value. Range is the largest value minus the smallest.',
			'Std dev shows how widely the values spread.',
			'First and Last are the values the column holds in the first and the last row that has one.',
			'Change Percentile column to choose which percentile the extra column shows.',
		],
		tip   => 'Statistics use the rows that are visible after joins and filters.',
		walkthrough => {
			title => 'Walk through: column statistics for Virginia counties',
			intro => 'This example uses the virginia_counties table in the data folder.',
			steps => [
				{ do => 'Open the virginia_counties table and click Column stats.', see => 'The stats page shows one row per column.' },
				{ do => 'Find the population row.', see => 'Min is 2214 and Max is 1150309.' },
				{ do => 'Look at the Distinct count for region.', see => 'There are 7 distinct regions.' },
				{ do => 'Look at Mean and Median for population.', see => 'Mean is much higher than Median. A few large counties pull the average up.' },
				{ do => 'Look at Range for population.', see => 'Min is 2214, so Range is 1148095.' },
			],
			result => 'Population is highly uneven. The maximum county is over 500 times larger than the minimum.',
		},
		try    => { href => '/stats?l=table:virginia_counties', label => 'Try statistics on Virginia counties' },
		routes => [ '/stats' ],
	},
	{
		id    => 'insights',
		part  => 'Charts and summaries',
		title => 'Find outliers and trends automatically',
		lead  => 'Insights scans your data and flags unusual values, changes over time, and repeating patterns.',
		steps => [
			'Open a table and click Insights.',
			'Each card shows one finding: an outlier, a period change, a top mover, or a seasonal pattern.',
			'An outlier is a value far outside the normal range for its group.',
			'A period change compares the most recent month to the one before it.',
			'A top mover is the category that changed the most between two periods.',
			'Seasonality means the same pattern repeats from one period to the next.',
			'Click View in chart on any card to open the chart that shows it.',
			'Click Summarize to read the findings as a few plain sentences.',
			'If the program has an AI key, tick Use AI for better prose first. Only the findings are sent, never your rows.',
		],
		tip   => 'Insights need a date column and a number column to detect period changes and top movers.',
		routes => [ '/insights' ],
	},
	{
		id    => 'ask',
		part  => 'Charts and summaries',
		title => 'Ask for a chart in plain English',
		lead  => 'Ask turns a question such as "sales by region as a pie chart" into a chart.',
		steps => [
			'Open a table and click Ask...',
			'Type what you want to see, for example: show me sales by region as a pie chart.',
			'Click Ask. The panel names the chart that it suggests.',
			'Click Run it to open that chart.',
			'Click Save to canvas to keep it as a card on a new canvas.',
		],
		tip   => 'Ask appears only when the person who runs the program has set an AI key. Only the column names and their types are sent, never your rows. A question can be up to 500 characters.',
	},

	# ---------------------------------------------------------------
	# Save and share
	# ---------------------------------------------------------------
	{
		id    => 'export',
		part  => 'Save and share',
		title => 'Save the data as a new file',
		lead  => 'Export writes the rows that you see to a new file.',
		steps => [
			'Click Export...',
			'Choose the folder and type a file name.',
			'The ending of the name chooses the format: .csv, .sql or .json.',
			'Click Save. The program writes a new file. Your source file is not changed.',
		],
		tip   => 'Export includes your joins, filters and duplicate setting. It saves only the columns you can see, in the order you see them. A column that you deleted is not saved.',
		routes => [ '/export' ],
	},
	{
		id    => 'print',
		part  => 'Save and share',
		title => 'Print the table',
		lead  => 'Print puts the header row and every row of the table on paper, not only the page on the screen.',
		steps => [
			'Arrange the table the way you want it. Move or delete columns, and click a header to sort.',
			'Click Print, to the right of Refresh.',
			'Your browser opens its print window. Choose a printer, or save the page as a PDF.',
			'Every page starts with a heading that names the filters and time range, so a printout says what it shows.',
			'To print only what is on the screen, click Print shown instead.',
			'A table of more than 10,000 rows asks first, because it can be hundreds of pages. Say OK, and the server makes a PDF for you.',
			'You can also click PDF at any time to get that file.',
			'The server makes a PDF of up to 50,000 rows. Whoever runs the server can change that with print_pdf_max_rows.',
		],
		tip   => 'Print uses the same rows as Export, so your joins and filters are included. A row that you deleted from the screen is still printed.',
		routes => [ '/export' ],
	},
	{
		id    => 'catalog',
		part  => 'Save and share',
		title => 'See all your data files at a glance',
		lead  => 'The dataset catalog lists every file in the data folder and shows which canvases use it.',
		steps => [
			'Open the home page and click Dataset catalog.',
			'Each row shows the file name, type, size, and when it was last changed.',
			'The Used by column lists the canvases that include this file.',
			'Click a file name to open it as a table.',
			'Use the catalog to check which canvases will be affected if a file changes.',
		],
		tip   => 'A file that appears in Used by is linked to a canvas. Moving or renaming it will break that canvas.',
		try   => { href => '/catalog', label => 'Open the dataset catalog' },
		routes => [ '/catalog' ],
	},
	{
		id    => 'canvas',
		part  => 'Save and share',
		title => 'Save a canvas with several charts',
		lead  => 'A canvas is a saved page that can hold tables and charts side by side.',
		steps => [
			'Open a table and set up the view that you want.',
			'Click New canvas...',
			'Type a name and click Save.',
			'Click Open canvas. The current table or chart is the first card.',
			'Click Add visual... to add another view from a data file.',
			'In that panel, choose the Aggregate a chart works out: Sum, Average, Median, Std dev, or a percentile.',
			'Drag a card by its header to move it. Use the Size menu to change its width and height. Click Remove in its header to take a card off the canvas; run the recipe again to put it back.',
			'Click Add text to put a title or an explanation on the canvas. The next chapter shows how.',
			'To show only a recent window on every card, choose a Time range and its column above the cards. Then click Apply range.',
			'Click Edit cross-row in a card header to see that card\'s cross-row columns, and to change or remove one.',
		],
		tip   => 'Click Canvases at the top of any page to see all your saved canvases. The home page lists them too. A banner appears if a data file has changed since the canvas was saved.',
		walkthrough => {
			title => 'Walk through: arrange and filter a canvas',
			intro => 'This example starts from a canvas with at least two visuals. Open one from the home page.',
			steps => [
				{ do => 'Click a bar or a slice in one chart.', see => 'The other cards show only rows for that value, and a chip names the filter.' },
				{ do => 'Click Clear on the filter chip.', see => 'Every card returns to the full data set.' },
				{ do => 'Open the Size menu in a card header and choose Half width.', see => 'The card takes half a row, and the cards beside it move to fit.' },
				{ do => 'Click Edit cross-row in a card header and click one of its columns.', see => 'The chip puts its column, function and name back in the fields, ready to change.' },
				{ do => 'Click Bookmarks, type a name and click Save.', see => 'A link to this exact view appears under the button.' },
				{ do => 'Click Print.', see => 'The browser print window opens with the canvas ready for paper or PDF.' },
				{ do => 'Click Save image, choose a size and click Save image in the panel.', see => 'The whole canvas is saved as one PNG picture, ready to post.' },
				{ do => 'To save just one chart, use the SVG, PNG or PDF button in its card header.', see => 'Chrome and Edge ask where to save it, with a file name based on the card. Other browsers save it in the downloads folder.' },
			],
			result => 'You filtered and arranged one dashboard, and saved a named view without changing any data file.',
		},
		routes => [ '/a/:id', '/canvases' ],
	},
	{
		id    => 'canvas-text',
		part  => 'Save and share',
		title => 'Add a title or an explanation to a canvas',
		lead  => 'A text card puts your own words on a canvas, in the font, size and colours that you choose.',
		steps => [
			'Open a saved canvas.',
			'Click Add text in the toolbar.',
			'Type your words in the Text box. Press Enter to start a new line.',
			'Choose how the text looks. The preview under the box changes as you choose.',
			'Click Add to canvas. The card appears at the end of the canvas, across its full width.',
			'Drag the card by its header to where you want it. The cards in the way move down.',
			'Use the Size menu in the header to make the card narrower, or to make it taller.',
			'To change the words or the look, double-click the text. You can also click Edit text in the header.',
			'Change what you want and click Save text. The card shows each change as you make it, and Cancel puts it back.',
			'To remove the card, click Remove in its header and confirm. Any card can be removed this way, not only text.',
		],
		tip   => 'Text is shown exactly as you type it, so HTML tags and Markdown appear as ordinary characters. A web address that starts with http:// or https:// becomes a link, which opens in a new tab. A filter never changes a text card, because a text card reads no data.',
		table => {
			caption => 'What you can choose for a text card',
			head    => [ 'Setting', 'What it does' ],
			rows    => [
				[ 'Font', 'Same as the page, Arial, Georgia, Times New Roman, Verdana, Trebuchet MS or Courier New.' ],
				[ 'Size (points)', 'Any whole number from 8 to 96. A new card starts at 14.' ],
				[ 'Alignment', 'Left, Centre or Right.' ],
				[ 'Text colour', 'Pick a colour, or tick Follow the theme to match the light or dark page.' ],
				[ 'Background', 'Pick a colour to fill the card, or tick None to leave it clear.' ],
				[ 'Bold and Italic', 'Tick either one, or both.' ],
				[ 'Hide the frame until pointed at', 'The card shows only its words until you point at it. This is ticked for a new card.' ],
			],
		},
		walkthrough => {
			title => 'Walk through: put a heading on a canvas',
			intro => 'This example starts from a canvas with at least one chart. Open one from the home page.',
			steps => [
				{ do => 'Click Add text and type Quarterly sales in the Text box.', see => 'The words appear in the preview under the box.' },
				{ do => 'Choose Georgia, type 24 for the size, choose Centre and tick Bold.', see => 'The preview shows large, bold, centred text.' },
				{ do => 'Click Add to canvas.', see => 'The heading appears below the other cards, with no frame around it.' },
				{ do => 'Point at the heading.', see => 'A frame appears, with a header above the words.' },
				{ do => 'Drag the header to the top of the canvas.', see => 'The heading moves to the top row, and the charts move down below it.' },
				{ do => 'Reload the page.', see => 'The heading is still at the top, in a row only as tall as its text.' },
			],
			result => 'You gave the canvas a heading that is saved with it and does not depend on any data file.',
		},
		routes => [],
	},
	{
		id    => 'share',
		part  => 'Save and share',
		title => 'Share a link to a view',
		lead  => 'A link can open the same table, filters and chart for another person.',
		steps => [
			'Open a chart, or a table that has at least one filter.',
			'Click Copy link. The program puts the address on your clipboard.',
			'Paste the address into an email or a chat message.',
		],
		tip   => 'On a table, Copy link appears when a filter is active. On a chart, it is always there. The other person needs access to the file.',
		routes => [],
	},
	{
		id    => 'share-canvas',
		part  => 'Save and share',
		title => 'Share a canvas with a signed link',
		lead  => 'A canvas share link lets anyone with the link view the canvas for 30 days.',
		steps => [
			'Open a saved canvas.',
			'Click Share... in the canvas toolbar.',
			'Click Make a link, then Copy link. The link is now on your clipboard.',
			'Send the link by email or in a message.',
			'To show the canvas inside another page of this site, click Copy embed code instead. The panel names any other sites where it works.',
			'The link stops working after 30 days. Click Make a new link to create another.',
			'If the panel says a restart ends the link, the server forgets its links when it stops.',
		],
		tip   => 'The link gives read-only access. To keep a copy of the canvas, click Download as JSON. Import canvas on the Canvases page reads it back.',
		routes => [],
	},

	# ---------------------------------------------------------------
	# Help
	# ---------------------------------------------------------------
	{
		id    => 'keyboard',
		part  => 'Help',
		title => 'Use the program with the keyboard',
		lead  => 'Every control can be used without a mouse.',
		steps => [
			'Press Tab to move to the next control. Press Shift+Tab to move back.',
			'Press Enter or Space to press a button or open a link.',
			'On a column heading, press Enter to sort. Press Shift+Left or Shift+Right to move the column.',
			'On a chart, press Tab until the resize grip has focus. Use the arrow keys to resize. Hold Shift for bigger steps.',
			'On a canvas, focus a card header and use the arrow keys to move the card. Hold Shift to move it to the edge.',
		],
		tip   => 'The page says each change out loud for screen readers.',
		routes => [],
	},
	{
		id    => 'preferences',
		part  => 'Help',
		title => 'Set your preferences',
		lead  => 'The Preferences page chooses how the program looks to you: the theme, and how many rows a table shows on a page.',
		steps => [
			'Click Preferences at the top of any page.',
			'Under Theme, choose Same as this device, Light or Dark.',
			'Same as this device is the choice until you change it. The program follows the light or dark setting on your computer or phone, even while a page is open.',
			'The page changes as soon as you choose. There is no Save button.',
			'Every other page follows, including pages that are open in other tabs.',
			'Tables and charts change with the page. A map keeps its usual colours.',
			'Under Tables, choose how many rows a table or pivot shows on each page: 25, 50, 100, 200 or All.',
			'The number takes effect from the next table you open. All can be slow for a big file.',
			'The Rows per page list under a long table changes that table only.',
		],
		tip   => 'The choice is saved in this browser, so another browser or computer keeps its own. Saved charts and printed pages always use the light colours.',
		try   => { href => '/preferences', label => 'Open your preferences' },
		routes => [ '/preferences' ],
	},
	{
		id    => 'log-in',
		part  => 'Help',
		title => 'Log in',
		lead  => 'A program shared by several people can ask for a password before it shows anything.',
		steps => [
			'If a Log in page appears, type the password and click Log in.',
			'Whoever runs the program chose the password. Ask them for it.',
			'After you log in, the page you asked for opens.',
			'Click Log out at the top of any page when you have finished.',
			'If you do nothing for a working day, you are logged out by yourself.',
			'After ten wrong passwords, the page asks you to wait a few minutes.',
		],
		tip   => 'Share and embed links still work without the password, until they expire. Anyone holding one sees that canvas.',
		try   => { href => '/login', label => 'Open the Log in page' },
		routes => [ '/login' ],
	},

	# ---------------------------------------------------------------
	# Cookbook: one real job each, from the files to a canvas.  The
	# full recipe, with the lookup script, is the POD's COOKBOOK.
	# ---------------------------------------------------------------
	{
		id    => 'dmarc',
		part  => 'Cookbook',
		title => 'See who is sending mail as your domain',
		lead  => 'DMARC reports say who sent mail that claimed to be from your domain. One canvas shows who, where and when.',
		steps => [
			'Mail services such as Gmail send a domain\'s owner a daily DMARC report, an XML file. Keep them in one folder.',
			'The Mail::Send::DKIM programs do this for you. They move each report into the dmarc-archive folder in your home folder.',
			'Ask whoever runs the program to set time_zone to UTC. Reports cover whole days in UTC, so each one then lands on its own day.',
			'On the home page, click Browse your files. Open the dmarc-archive folder.',
			'Click Select all, then Combine selected. Every report is now one table, one row for each sending address.',
			'Click Calc fields... and save a column named dmarc. The formula is in the box below.',
			'Save a second column named day, with the formula span(report_metadata_date_range_begin, \'1d\'). It turns the report\'s time into a date.',
			'The program cannot tell where an address is by itself. A lookup file says, made from DB-IP\'s free address files.',
			'The Cookbook\'s recipe makes that file with its addresses line. Ask whoever runs the program to put the DB-IP files in place.',
			'Click Lookups... and save a lookup named places. Use file lookups/ip-places.csv, key ip and column row_source_ip.',
			'Each row now has a country, a city, a latitude, a longitude and the owner of the network.',
			'Click New canvas..., type a name such as DMARC, and click Save. Open the canvas.',
			'Add a bar chart of row_count by identifiers_header_from, with the filter dmarc equals fail. It shows which domains are forged.',
			'Add a heatmap with identifiers_header_from across and owner down, summing row_count. It shows who forges which domain.',
			'Add a map with latitude, longitude and size row_count, and country boundaries. It shows where the forged mail comes from.',
			'Add a stacked bar chart: category day, series dmarc, value row_count. It shows good and forged mail each day.',
			'Add a line chart of row_count by day, one line for each report_metadata_org_name. It shows the trend, and a reporter that goes quiet.',
			'Add a table of the rows where dmarc equals pass. It should list only your own mail servers.',
			'The places come from DB-IP, whose free licence asks you to credit them with a link. Click Add text in the canvas toolbar.',
			'Type IP Geolocation by DB-IP: https://db-ip.com (CC BY 4.0). A web address in a text card becomes a link.',
			'Choose size 9, Right and Italic, and keep Hide the frame until pointed at. Click Add to canvas.',
			'Drag the credit under the map. Shared and embedded copies of the canvas show it too.',
			'The manual\'s Cookbook has this whole canvas as a recipe. Paste it on the Recipes page and click Run.',
			'Click Run recipe again on the canvas to add new reports. A recipe reads every file in the folder each time.',
		],
		tip   => 'The dmarc formula: if(row_policy_evaluated_dkim = \'pass\', \'pass\', if(row_policy_evaluated_spf = \'pass\', \'pass\', \'fail\')). A canvas saved by hand keeps the files it was saved with. One made by a recipe reads the folder again each time it runs.',
		walkthrough => {
			title => 'Walk through: follow one sender',
			intro => 'This example starts on the DMARC canvas. Add a treemap of row_count by owner first.',
			steps => [
				{ do => 'Click the biggest tile in the treemap.', see => 'Every other card shows only that network: its domains, its days and its places on the map.' },
				{ do => 'Look at the heatmap of days.', see => 'A run of days is a campaign. One cell alone is a one-off.' },
				{ do => 'Look at the pie of row_policy_evaluated_disposition.', see => 'It shows how much forged mail was put in spam or refused, and how much was delivered.' },
				{ do => 'Click Clear on the filter chip.', see => 'Every card shows all the senders again.' },
			],
			result => 'You found who forged your domain, from where and on which days, without changing a report.',
		},
		routes => [],
	},

	{
		id    => 'tiktok',
		part  => 'Cookbook',
		title => 'See how your TikTok videos are doing',
		lead  => 'TikTok Studio gives you a zip file of daily numbers. A recipe turns it into one canvas, with no unzipping.',
		steps => [
			'This needs Database::BI version 0.028.1 or later. An older copy cannot read a zip file.',
			'Sign in to TikTok on the web and open TikTok Studio. Go to Analytics.',
			'Choose the period to look at, such as the last 7 days. Click Download data.',
			'Your browser saves a file such as Overview_2026-12-20_1798295556_name.zip.',
			'Leave the file zipped. The zip holds one spreadsheet, Overview.xlsx, and the program reads it from inside the zip.',
			'The sheet has one row for each day. Its columns are Date, Video Views, Profile Views, Likes, Comments and Shares.',
			'The Date column has no year, such as December 20. The recipe supplies the year with a set YEAR line.',
			'Click Recipes at the top of any page. Click Load a file and choose tiktok-overview.recipe from the recipes folder of the distribution. Or copy the recipe from the Cookbook into the box.',
			'Find the data line. Change the name in it to the file you downloaded. A line that starts with ~/ is in your home folder.',
			'Change the number on the set YEAR line if the days were not in 2026.',
			'Click Check. The Result lists what Run would do, and changes nothing.',
			'Click Run. The Result links to a canvas named TikTok overview.',
			'The canvas shows views each day, likes, shares, engagement and profile visits, and the best day of the week.',
			'Engagement is likes, comments and shares together, for each 100 views. A day with no views counts as 0.',
			'Download a newer file each week. Change the name on the data line, then click Run recipe again on the canvas.',
			'To stack several downloads of one year, use data files with a star in the name, such as Overview_*.zip.',
			'Whoever runs the program can run the recipe from a terminal with bi-recipe tiktok-overview.recipe.',
		],
		tip   => 'A period that crosses New Year needs one download for each year, because the file has no year. Run the recipe once for each, with set YEAR changed. In a formula a column named Video Views is written Video_Views. In a card it is quoted.',
		walkthrough => {
			title => 'Walk through: your best day of the week',
			intro => 'This example starts on the TikTok overview canvas, after you have run the recipe.',
			steps => [
				{ do => 'Look at the line card named Video views each day.', see => 'It shows how many people watched on each day of the period.' },
				{ do => 'Look at the bar card named Engagement per 100 views.', see => 'A tall bar is a day when more of the people who watched did something about it.' },
				{ do => 'Look at the bar card named Average views by day of the week.', see => 'It shows which weekday brings the most views, from Monday to Sunday.' },
				{ do => 'Look at the table named The numbers.', see => 'It lists every day with its views, likes, comments, shares and engagement.' },
			],
			result => 'You saw which days and which weekday work best for your videos, from one file.',
		},
		routes => [],
	},

	{
		id    => 'youtube',
		part  => 'Cookbook',
		title => 'See how your YouTube videos are doing',
		lead  => 'YouTube Studio gives you a zip of three files. A recipe turns them into four canvases.',
		steps => [
			'Open YouTube Studio and go to Insights. Choose the period to look at.',
			'Click Advanced mode.',
			'Click the download icon in the top right-hand corner, and choose the CSV format.',
			'Your browser saves a zip with a name such as Content 2026-11-30_2026-12-28 Your Name.zip.',
			'The zip holds three files. Totals.csv has the channel\'s views for each day. Chart data.csv has the same for each of the top videos.',
			'Table data.csv has one row for each video: views, watch time, subscribers, thumbnail impressions and click-through rate. Its first row is the channel\'s total.',
			'Leave the zip as it is. Each data line of the recipe names the zip and then the file in it, so there is nothing to unpack.',
			'Find the set zip line near the top of the recipe. Change the name in it to the file you downloaded.',
			'Click Recipes at the top of any page. Click Load a file and choose youtube-content.recipe from the recipes folder of the distribution.',
			'Click Check. The Result lists what Run would do, and changes nothing.',
			'Click Run. The Result links to four canvases, one for each file and one for all three.',
			'The first canvas shows views for each day, and the average for each day of the week.',
			'The second shows the top ten videos by views, by watch time and by click-through rate, and a table of every video.',
			'The third shows each day as a stacked bar, split by video.',
			'The fourth, YouTube: Combined Data, joins the three files. Each row is a top video on a day, with its own figures and the channel\'s views that day.',
			'The fourth canvas has the day, video and channel figures in one place. It covers only the top videos, the ones in Chart data.csv.',
			'A video\'s name has the year it was published after it. Two videos called Silent Night then show as Silent Night 2025 and Silent Night 2026.',
			'Next month, download a new file, change the name on the set zip line, and click Run.',
			'Whoever runs the program can run the recipe from a terminal with bi-recipe youtube-content.recipe.',
		],
		tip   => 'Naming a file inside a zip, and the weekday bars, need Database::BI version 0.028.1 or later. In a formula a column named Video title is written Video_title. In a card it is quoted. A column with brackets in its name, such as Watch time (hours), cannot be used in a formula.',
		walkthrough => {
			title => 'Walk through: which video is carrying the channel',
			intro => 'This example starts on the YouTube: each video canvas, after you have run the recipe.',
			steps => [
				{ do => 'Look at the bar card named Views by video.', see => 'The tallest bar is the video most people watched in the period.' },
				{ do => 'Look at the bar card named Thumbnail click-through rate.', see => 'A tall bar is a video whose picture made people click. It only counts videos with over 100 impressions.' },
				{ do => 'Open the canvas YouTube: top videos each day.', see => 'Each colour is one video, so you can see which one drove a busy day.' },
			],
			result => 'You saw which videos bring the views, and which thumbnails work, from one download.',
		},
		routes => [],
	},

	# ---------------------------------------------------------------
	# For maintainers
	# ---------------------------------------------------------------
	{
		id    => 'recipes',
		part  => 'Save and share',
		title => 'Build canvases from a recipe',
		lead  => 'A recipe is a short text that says which data to read and what to make from it. Run it again to bring everything up to date.',
		steps => [
			'Click Recipes at the top of any page.',
			'Click Use this example under An example. The recipe appears in the box.',
			'The first line names the recipe. The data line says which table to read.',
			'A field line saves a calculated field, as the Calc fields panel does.',
			'The canvas line starts a canvas. Each card is indented under it, and its settings are indented under the card.',
			'Click Check. The Result lists what Run would do, and changes nothing.',
			'Click Run. The Result links to the new canvas.',
			'Change the recipe and click Run again. The same canvas is brought up to date, so its address stays the same.',
			'A canvas made by a recipe has a Run recipe again button. It reads the data afresh, so new files in a folder are included.',
			'Write a recipe in any text editor, then click Load a file to bring it in. Files often end in .recipe.',
			'Click Copy to put the recipe in the box on the clipboard.',
			'Click Save, which appears once you change the recipe, to write it to a file.',
			'To change a recipe behind a canvas, click its Edit. Click Run to save the change, or Cancel to put back what the box held.',
			'Whoever runs the program can also run a recipe with bi-recipe, for example every night from cron.',
		],
		tip   => 'A mistake is listed with its line number. Click the line number to jump to it. A line that starts with # is a note for people, and is not read.',
		table => {
			caption => 'What a recipe can say',
			head    => [ 'Line', 'What it does' ],
			rows    => [
				[ 'recipe "Name"', 'Names the recipe. It is always the first line.' ],
				[ 'set folder "~/reports"', 'Gives a name to a value. Write $folder anywhere to use it. $TMPDIR is set already, to the temporary folder.' ],
				[ 'data table sales', 'Reads a table. Also file "PATH", files "PATTERN", url "ADDRESS" or mariadb SERVER/TABLE.' ],
				[ 'join table regions on region', 'Merges another table in, matching the region columns.' ],
				[ 'stack file "PATH"', 'Adds the rows of another file below.' ],
				[ 'field margin = price - cost', 'Saves a calculated field.' ],
				[ 'addresses "$TMPDIR/ip.csv" from address', 'Writes a lookup file saying where each IP address is, in lookups/ or $TMPDIR. Indent ranges "FILE" lines under it.' ],
				[ 'lookup places file "$TMPDIR/ip.csv" key ip column address', 'Saves a lookup, as the Lookups panel does.' ],
				[ 'canvas "Name"', 'Makes a canvas. Indent its cards under it.' ],
				[ 'export "out.csv" to "~/reports"', 'Writes the rows to a file. Indent where and columns lines under it.' ],
			],
		},
		walkthrough => {
			title => 'Walk through: a card from a recipe',
			intro => 'This example starts on the Recipes page with the example in the box.',
			steps => [
				{ do => 'Change value sum of amount to value avg of amount, then click Run.', see => 'The Result says the canvas was updated.' },
				{ do => 'Click the canvas name in the Result.', see => 'The bar chart now shows the average sale for each region.' },
				{ do => 'Go back, add the line where region is North under the bar card, and click Check.', see => 'The Result says the recipe reads well.' },
				{ do => 'Change region to regoin in that line and click Run.', see => 'Cards that could not be drawn names the bar card and its line.' },
			],
			result => 'You changed a canvas by changing its recipe, and found a mistake by its line number.',
		},
		routes => [ '/recipes' ],
	},
	{
		id    => 'alerts-panel',
		part  => 'Save and share',
		title => 'Get alerts from a canvas without cron',
		lead  => 'The Alerts panel of a saved canvas keeps limits on its numbers and tells you when one is crossed.',
		steps => [
			'Open a saved canvas and click Alerts... in the toolbar.',
			'Choose a number: Rows, or a total, average, smallest, largest or count of different values of a column.',
			'Choose a comparison and type a limit, then click Add limit. Add as many limits as you need.',
			'To hear about a crossing that stays crossed only now and then, type a time such as 6h under Repeat an alert at most every.',
			'Tick Also say when it clears to hear when the number is back inside its limit.',
			'Click Save, then Check now. The panel shows the numbers and lists what was announced under Recent alerts.',
			'Click Try it to see what would be announced, without recording or sending anything.',
		],
		tip   => 'The server checks on its own only when whoever runs it sets alert_every, and it sends mail or messages only when they set alert_notify_cmd. Without those, alerts are listed in the panel.',
		routes => [],
	},
	{
		id    => 'alerts',
		part  => 'For maintainers',
		title => 'Alert when a number crosses a limit',
		lead  => 'The bi-alert script checks a canvas measure and signals when it crosses a threshold.',
		steps => [
			'The script is installed as bi-alert. In a copy of the source it is script/bi-alert.',
			'Run bi-alert --help to see all options.',
			'Pass --analysis with the canvas id and --threshold with the measure, comparison and value.',
			'For example: bi-alert --analysis abc123 --threshold count:gt:0 exits with code 1 when count is above 0.',
			'Pass --analysis or --threshold more than once to check several in the same run.',
			'Prefix a threshold with an analysis id, such as abc123:count:gt:10, to check a second canvas.',
			'Pass --dry-run to run the check and print the result without sending anything. A dry run does not count towards --suppress.',
			'A threshold that stays crossed is only worth hearing about once, so pass --suppress 1h to be told at most hourly.',
			'The script remembers the last alert in a small state file, and forgets it when the crossing ends.',
			'Pass --recovery to be told when the crossing ends as well as when it starts.',
			'The script can only see a crossing end when it remembers one starting, so --recovery keeps its state file.',
			'Pass --notify-cmd with a command such as mail to have the script deliver the alert and the recovery itself.',
			'Wire the script into a cron job or a monitoring system to get automatic alerts. Or set alert_every and use the Alerts panel on the canvas.',
		],
		tip   => 'Exit code 0 means no alert: the threshold was not crossed, or it was crossed and already reported in this period. Exit code 1 means it was crossed and reported now. Exit code 3 means a crossing that was reported has ended, which is what --recovery asks for. Exit code 2 means an error. When one run reports a crossing and a recovery together, exit code 1 wins.',
		routes => [],
	},
	{
		id    => 'geocode',
		part  => 'For maintainers',
		title => 'Look up place names before anyone opens the map',
		lead  => 'The bi-geocode script finds the coordinates of every place in a column and keeps them for the map.',
		steps => [
			'The script is installed as bi-geocode. In a copy of the source it is script/bi-geocode.',
			'Pass --spec with the table, and --col with the column that holds the place names.',
			'Give --col twice for a place split over two columns, such as --col Address --col Country.',
			'For example: bi-geocode --spec table:virginia_counties --col county --region US.',
			'Pass --text to add the same words to the end of each place, as Add to each place does on the map.',
			'For example, --text \'Virginia, USA\' looks up Accomack as Accomack, Virginia, USA.',
			'Pass --region with a country code, such as GB or US, when the names could be in several countries.',
			'Pass --dry-run to look the places up without keeping the result.',
			'Places the local data does not know are looked up on OpenStreetMap, one each second. Pass --offline to stop that.',
			'Run it again at any time. Places that it already knows are not looked up twice.',
		],
		tip   => 'The map with a Place-name column then opens at once, because no place has to be looked up. The script needs Geo::Coder::List 0.39 and Geo::Coder::Free 0.48 or later. OpenStreetMap also needs Geo::Coder::OSM 0.03 or later. Exit code 0 means success.',
		routes => [],
	},
	{
		id    => 'settings',
		part  => 'For maintainers',
		title => 'Change the program settings',
		lead  => 'A file called database_bi.conf in the application folder changes how the program runs.',
		steps => [
			'Create database_bi.conf next to the script folder. It holds one Perl hash, such as { data_dir => \'/srv/data\' }.',
			'data_dir is the folder that the home page lists. It can be a full path or a path inside the application folder.',
			'uploads_dir is where dropped files are kept. Set it when the application folder cannot be written.',
			'model_dir holds the saved canvases and settings. It must not be inside data_dir.',
			'Set page_cache_dir to keep a copy of the Catalog and Tutorial pages on disc. page_cache_duration says for how long.',
			'cache_dir is where the places found for maps, the extracts and the page cache are kept. CACHEDIR or CACHE_DIR in the environment wins over it.',
			'Set time_zone to UTC, local or an offset such as +05:30. A time that ends in Z or +01:00 is then read on that clock. Names such as Europe/London are not read.',
			'Set json_flatten to 1 to split nested JSON objects into columns, named by their path, such as address.city. Both settings apply to the whole server, not to one file.',
			'Set alert_every, such as 15m, to have the server check every canvas that has alert limits. Set alert_notify_cmd to a shell command, such as mail, that delivers what it announces.',
			'Set ai_api_key to show the Ask button and the AI choice on the insights page.',
			'Restart the program after you change the file.',
		],
		tip   => 'Every setting is optional. Without the file, the program lists the data folder and keeps its own files in .bi and .uploads.',
		routes => [],
	},
	{
		id    => 'developers',
		part  => 'For maintainers',
		title => 'Where this page lives',
		lead  => 'This tutorial is part of the application. It is not in the Perl documentation.',
		steps => [
			'The text of this page is a list of chapters in lib/Database/BI/Tutorial.pm.',
			'The page itself is templates/web/en/tutorial.html.tt. The route is GET /tutorial.',
			'To add a chapter, add one entry to the list. Give it a title, a short lead, the steps, and the routes that it covers.',
			'Each page finds its Help link through the action map in the same module. Add a new page action there.',
			'Run prove -l t/tutorial.t. The test fails if a GET page has no chapter and no reason to be exempt.',
			'Read README.md for how to start the program and run the full test suite.',
		],
		tip   => 'Keep the words simple. The test also checks that no step is a very long sentence.',
		routes => [],
	},
);

my @FAQ = (
	{
		question => 'Where do I start?',
		answer   => 'Click a file on the home page, then read A five-minute tour. Try the sales table: it is small.',
	},
	{
		question => 'Will this change my data file?',
		answer   => 'No. Sorting, filters, merges, charts and deleted rows change only what you see. Export writes a new file, and your source file stays as it was.',
	},
	{
		question => 'I cannot see the button that the tutorial names.',
		answer   => 'Some buttons appear only when they can work. Time range needs a date column. Ask needs an AI key. Copy link on a table needs a filter. Merge and the charts need an open table.',
	},
	{
		question => 'How do I get back to where I was?',
		answer   => 'Click a step in the breadcrumb under the title, or click Home at the top. Your browser Back button works too.',
	},
	{
		question => 'How do I keep my work?',
		answer   => 'Calculated columns, groups, lookups and date formats are saved for the file at once. For a view with filters and charts, save a canvas, or copy the link.',
	},
	{
		question => 'My numbers sort or add up wrongly.',
		answer   => 'The cells may hold text, such as a number with a unit. Charts and totals use only cells that read as numbers. Check the column in Column stats.',
	},
	{
		question => 'The file is not in the list. What can I do?',
		answer   => 'Put the file in the data folder, or open it from Browse your files. The program only lists files that it can read.',
	},
	{
		question => 'A JSON file shows address as text, not columns.',
		answer   => 'A nested object is shown as JSON text unless the maintainer sets json_flatten to 1. Then each value is its own column, such as address.city. A list is always shown as text.',
	},
	{
		question => 'Can I open a file with one JSON object on each line?',
		answer   => 'Yes. A file ending .jsonl or .ndjson is a JSON Lines file, and each line is a row. A large one is read a line at a time, so it does not fill the memory.',
	},
	{
		question => 'A time near midnight falls on the wrong day.',
		answer   => 'A time that ends in Z or an offset, such as +01:00, names one moment. If the maintainer set time_zone, it is moved to that clock before filters, ranges and buckets read it. Without it, the time is read as written. A time with no zone is always read as written, and the table shows every cell as it was written.',
	},
	{
		question => 'The home address shows one file, not the list.',
		answer   => 'The program was started with the name of that file. Click Home in the breadcrumb to see the list. To stop this, start the program without a file name.',
	},
	{
		question => 'The program says that only one database can be opened.',
		answer   => 'You named more than one file when you started the program. Name one, then use Merge or Combine on its page to add the others. To open a whole folder as one table, tick its files in Browse your files and click Combine selected.',
	},
	{
		question => 'Can I open all the files in a folder as one table?',
		answer   => 'Yes, if they are in the same format. Open the folder in Browse your files, click Select all, then click Combine selected. A source_file column names the file each row came from.',
	},
	{
		question => 'The table says its extract is stale.',
		answer   => 'The file has changed since its fast copy was made, so the file itself was read. Run bi-extract --all to make the copy again.',
	},
	{
		question => 'An extracted column says (unparseable).',
		answer   => 'The pattern did not match the value in that row. Those rows are kept and grouped together, so you can see how many there are.',
	},
	{
		question => 'Delta shows no rows.',
		answer   => 'The two columns hold the same value in every row, so Delta removed them all. Remove the filter label above the table to see the rows again.',
	},
	{
		question => 'Export left out a column, or put the columns in a new order.',
		answer   => 'Export saves the columns that the table shows now, in the order that it shows them. A column that you deleted is not saved. Reload the page to get it back.',
	},
	{
		question => 'New columns appeared that are not in my file.',
		answer   => 'A lookup or an extraction adds them. Open the Lookups or Extract fields panel to see them. Delete one there, or skip a lookup in this view.',
	},
	{
		question => 'The table says its saved columns could not be added.',
		answer   => 'The file has changed, and a saved column can no longer be worked out. The note names it. Click the panel the note names, then correct or delete it.',
	},
	{
		question => 'A chart or map is blank after D3 or Leaflet was moved to another server.',
		answer   => 'The pages only load scripts from the servers in the configuration. Set d3_url or the leaflet keys to the new address, and the page allows it.',
	},
	{
		question => 'Can I show a canvas on another web site?',
		answer   => 'Only on the sites that whoever runs the program has listed. The Share panel names them. On any other site the canvas is refused, so send the share link instead.',
	},
	{
		question => 'How do I post a canvas on social media?',
		answer   => 'Click Save image and choose 1200 x 630 or the square size. The PNG holds every card as the canvas shows it. Attach it to your post.',
	},
	{
		question => 'Can someone on another computer open it?',
		answer   => 'Only with a password. At first the program answers only the computer it runs on. Whoever runs it can set a password, then open it to others.',
	},
	{
		question => 'The page says the server does not answer to that name.',
		answer   => 'Open it as localhost or by its number address instead. To use a name, whoever runs the program adds it to allowed_hosts in the configuration file.',
	},
	{
		question => 'A folder or file says it is not available here.',
		answer   => 'Whoever runs the program has chosen which folders it may use, and that one is outside them. Choose a file or folder inside, or ask them to add it.',
	},
	{
		question => 'Import from a web page refuses the address.',
		answer   => 'The page is on this computer or a private network, and the program only reads pages on the public internet. Whoever runs it can name intranet sites it may read.',
	},
	{
		question => 'Export says exports are saved only in the export folders.',
		answer   => 'Whoever runs the program has chosen the folders exports go to. The Export panel opens on one of them, so save there.',
	},
	{
		question => 'Export will not save into a folder whose name starts with a dot.',
		answer   => 'Those folders hold settings for other programs, so saving there is refused. Choose another folder.',
	},
	{
		question => 'Export says the name is already there and is not a plain file.',
		answer   => 'A folder or a link has that name, and Export only replaces an ordinary file. Type another file name.',
	},
	{
		question => 'Ask says the AI has been asked too often this hour.',
		answer   => 'Whoever runs the program limits how often it asks the AI each hour. Try again later. Insights still work, without the AI wording.',
	},
	{
		question => 'A chart says it cannot be drawn.',
		answer   => 'The page says why, for example a column that the view does not have. Click Back, then choose other columns.',
	},
	{
		question => 'The program will not open my file.',
		answer   => 'Check the end of the file name. The program reads CSV, TSV, PSV, XLSX, XML, JSON, SQLite and Berkeley DB files, including AmberDB tables, and any of them zipped with gzip.',
	},
	{
		question => 'Accents and symbols look wrong in my file.',
		answer   => 'Drop the file on the page again. The program reads Windows-1252 and UTF-16 files as well as UTF-8, and the table page says which one it used.',
	},
	{
		question => 'My JSON file shows a list of tables, not rows.',
		answer   => 'The file holds more than one list of rows, such as findings and hosts. Each list is a table. Click the one you want.',
	},
	{
		question => 'The program says my JSON file holds no table.',
		answer   => 'It needs a list of objects, or an object that holds one. A value inside a row that holds more data is shown as JSON text.',
	},
	{
		question => 'The page is dark, but my saved chart is white.',
		answer   => 'This is on purpose. Saved charts and printed pages always use the light colours, so that they look the same to whoever receives them.',
	},
	{
		question => 'My text on a canvas is hard to read in the dark theme.',
		answer   => 'A colour that you pick stays the same in both themes. Tick Follow the theme, or give the card a background colour too.',
	},
	{
		question => 'Why are a lookup\'s columns empty, with a note above the table?',
		answer   => 'The lookup\'s file is no longer in the data folder. The note names the lookup and the file. Put the file back, or change or delete the lookup with Lookups.',
	},
	{
		question => 'My canvas does not show the new files in the folder.',
		answer   => 'A canvas keeps the files it was saved with. Make it from a recipe with data files instead, and click Run recipe again to read the folder afresh. The chapter Build canvases from a recipe shows how.',
	},
	{
		question => 'I cannot find the controls on my text card.',
		answer   => 'The card hides its frame and header until you point at it. Point at the text, or double-click it to open its settings.',
	},
	{
		question => 'My text card is too tall or too short.',
		answer   => 'A card one row high is as tall as its text when its row holds only text. Next to a chart, it is as tall as the chart. Choose 2 rows high in the Size menu for a taller card.',
	},
	{
		question => 'Undo did not bring back my text card.',
		answer   => 'Undo and Redo step through filters and other page state. They do not undo a change to a card, so a removed card has to be added again.',
	},
	{
		question => 'Can I open a MariaDB or MySQL database?',
		answer   => 'Yes, once the server has been added to mariadb_servers in the configuration file. The home page then has a card for it, which lists its tables. Choose a table to open it. You can also type mariadb:shop/orders in the path box, or in Merge and Combine. Only a page of the table is read at a time, until you filter it.',
		link     => { text => 'the configuration file', href => 'https://github.com/nigelhorne/Database-BI#configuration' },
	},
	{
		question => 'A number filter leaves out my blank cells.',
		answer   => 'This is on purpose. Less than and greater than compare numbers, so a blank or a word in the cell does not match. Use the empty filter to find blank cells.',
	},
	{
		question => 'The program does not remember my theme.',
		answer   => 'The choice is saved in this browser. A private window forgets it when you close the window. If the browser will not save it, the Preferences page says so.',
	},
	{
		question => 'My chart is empty.',
		answer   => 'Check that you chose a number column for the value. Check also that your filters still show some rows.',
	},
	{
		question => 'A merge added blank cells.',
		answer   => 'The two tables had no matching value in the key columns. Check the spelling and the type of the values.',
	},
	{
		question => 'My changes disappeared.',
		answer   => 'A filter or a join lives in the page address. Save the view as a canvas, or copy the link before you close the page.',
	},
	{
		question => 'A table in my SQLite file says Cannot be opened.',
		answer   => 'The name of that table has characters other than letters, digits and underscores, such as a colon or a space. The other tables in the file still open. To open this one, rename it in a copy of the file. The message shows the command to use.',
	},
	{
		question => 'The page says Page not found.',
		answer   => 'The address names a table, a canvas or a page that is not there. Use the breadcrumb or Go to Home to find it again.',
	},
	{
		question => 'Some words are not spelled the way I expected.',
		answer   => 'The pages follow the language your browser asks for. English (United States) gets American spelling, such as color. Any other English gets British spelling, such as colour.',
	},
	{
		question => 'My recipe made a second canvas instead of changing the first.',
		answer   => 'A recipe changes only the canvases it made, found by the recipe name and the canvas name. Rename either one, and it makes a new canvas.',
	},
	{
		question => 'My recipe cannot find a file.',
		answer   => 'A path that does not start with / or ~ is read from the data folder. Write the whole path, or start it with ~/ for your home folder.',
	},
);

my @GLOSSARY = (
	{ term => 'Aggregate',   meaning => 'Work one number out of many, such as a sum, an average or a count.' },
	{ term => 'Berkeley DB', meaning => 'A database file that ends in .db. An AmberDB table is one of these. It has no column names, so its columns are called field1, field2 and so on.' },
	{ term => 'Breadcrumb',  meaning => 'The row of links that shows each page between Home and this one.' },
	{ term => 'Browser',     meaning => 'The program that shows web pages, for example Firefox or Chrome.' },
	{ term => 'Bin',         meaning => 'One bar of a histogram: a range of values, such as 10 to 20.' },
	{ term => 'Canvas',      meaning => 'A saved page with several tables and charts.' },
	{ term => 'Card',        meaning => 'One box on the home page or on a canvas. It holds a file, a chart or a table.' },
	{ term => 'Cell',        meaning => 'One value in a table, at one row and one column.' },
	{ term => 'Category',    meaning => 'A column whose values are names or labels, such as region. A chart groups rows by it.' },
	{ term => 'Chart',       meaning => 'A picture of numbers, for example a bar chart.' },
	{ term => 'Chip',        meaning => 'A small label above a table that names an active filter. Click its x to remove it.' },
	{ term => 'Column',      meaning => 'One kind of value in a table, for example the price column.' },
	{ term => 'Combine',     meaning => 'Put the rows of one file under the rows of another file.' },
	{ term => 'Cross-row column', meaning => 'A column worked out from several rows, for example a running total.' },
	{ term => 'CSV',         meaning => 'A text file with values separated by commas.' },
	{ term => 'Data file',   meaning => 'A file with rows and columns that the program can read.' },
	{ term => 'Delta',       meaning => 'Keep only the rows where two columns hold different values.' },
	{ term => 'Recipe',      meaning => 'A short text that says which data to read and what canvases and files to make from it.' },
	{ term => 'DMARC',       meaning => 'A rule a domain publishes so that mail services can spot mail that pretends to be from it. They send the owner reports.' },
	{ term => 'Cross-filter', meaning => 'Click a bar or slice on a canvas, and the other cards show only the matching rows.' },
	{ term => 'Duplicate',   meaning => 'A row that is exactly the same as another row.' },
	{ term => 'Export',      meaning => 'Write the rows that you see to a new file.' },
	{ term => 'Expression',  meaning => 'A small formula, for example revenue - cost.' },
	{ term => 'Filter',      meaning => 'A rule that hides rows which do not match.' },
	{ term => 'Geocode',     meaning => 'Change a place name into a latitude and a longitude.' },
	{ term => 'Join',        meaning => 'Add columns from a second table by matching a shared value. The screen calls it Merge.' },
	{ term => 'Key',         meaning => 'A column whose values match a column in another table, such as a customer number.' },
	{ term => 'Lookup',      meaning => 'Columns added from a second file and saved, so they appear each time you open the table.' },
	{ term => 'Maintainer',  meaning => 'The person who installs and runs the program and sets its settings.' },
	{ term => 'Merge',       meaning => 'Add columns from a second table by matching a shared value.' },
	{ term => 'Outlier',     meaning => 'A value far from the others, such as one very large sale.' },
	{ term => 'Panel',       meaning => 'A box that opens under the toolbar when you click a button that ends in three dots.' },
	{ term => 'Pattern',     meaning => 'A short rule that describes text, used to pull a part out of a cell.' },
	{ term => 'Percentile',  meaning => 'The value below which a share of the rows fall. The 90th percentile is above 90 of 100 rows.' },
	{ term => 'JSON Lines', meaning => 'A text file with one JSON object on each line.' },
	{ term => 'Pivot table', meaning => 'A grid that summarises rows and columns.' },
	{ term => 'PSV',         meaning => 'A text file with values separated by pipe characters.' },
	{ term => 'Row',         meaning => 'One record in a table.' },
	{ term => 'Schema',      meaning => 'The list of tables in a database file, with the columns of each.' },
	{ term => 'Server',      meaning => 'The program on a computer that sends pages to your browser.' },
	{ term => 'SQLite',      meaning => 'A database file that can hold more than one table.' },
	{ term => 'Table',       meaning => 'Rows and columns on the screen. A database file can hold several tables.' },
	{ term => 'Toolbar',     meaning => 'The row of buttons above a table, such as Merge, Combine and the charts.' },
	{ term => 'Time bucket', meaning => 'One group for each hour, day, month or other period.' },
	{ term => 'Time zone',   meaning => 'The clock that times are read on, set by the maintainer.' },
	{ term => 'Time range',  meaning => 'A recent window, such as the last 30 days, worked out from today.' },
	{ term => 'TSV',         meaning => 'A text file with values separated by tab characters.' },
	{ term => 'URL',         meaning => 'The address of a web page, shown in the address bar.' },
	{ term => 'XLSX',        meaning => 'An Excel spreadsheet file.' },
	{ term => 'XML',         meaning => 'A text file with data inside tags.' },
);

# Routes that are GET pages but are not chapters.  Every entry needs a reason:
# it is a decision to leave a page out of the tutorial, not an accident.
# Actions that render a page, mapped to the chapter that helps with that page.
# The layout turns this into a "Help: ..." link beside the main Tutorial link,
# so a reader on the pie chart screen lands on the pie chart chapter.  A new
# page action belongs here; t/tutorial.t checks that every covered GET route
# has an entry.
my %ACTION_CHAPTERS = (
	index          => 'open-file',
	browse         => 'other-files',
	open_file      => 'read-table',
	import_url     => 'web-table',
	view           => 'read-table',
	join_tables    => 'join',
	combine_tables => 'combine',
	export_data    => 'export',
	tables_view    => 'other-files',
	graph_view     => 'line-chart',
	pie_view       => 'pie-chart',
	heatmap_view   => 'heatmap-chart',
	bar_view       => 'bar-chart',
	folder_view    => 'folder',
	pivot_view     => 'pivot',
	stats_view     => 'stats',
	insights_view  => 'insights',
	scatter_view   => 'scatter-chart',
	stacked_view   => 'stacked-chart',
	combo_view     => 'combo-chart',
	treemap_view   => 'treemap-chart',
	histogram_view => 'histogram-chart',
	wordcloud_view => 'wordcloud-chart',
	map_view       => 'map-chart',
	canvas_render  => 'canvas',
	catalog_view   => 'catalog',
	canvases_view  => 'canvas',
	recipes_view   => 'recipes',
	preferences    => 'preferences',
	login_form     => 'log-in',
);

my %EXEMPT_ROUTES = (
	'/a/:id/visual/:n/:fmt'    => 'per-visual CSV/PNG download; not a navigable page',
	'/api/analyses'            => 'JSON for the saved-canvas list',
	'/api/recipes'             => 'JSON for the recipes behind the saved canvases, for scripts',
	'/api/analyses/:id'        => 'JSON for one saved canvas',
	'/api/analyses/:id/export' => 'JSON export of one saved canvas',
	'/api/analyses/:id/alerts' => 'JSON for the limits and recent alerts in a canvas\'s Alerts panel',
	'/api/columns'             => 'JSON list of columns for the join and filter panels',
	'/api/dirs'                => 'JSON folder list for the browse and export panels',
	'/api/range'               => 'JSON min/max ISO dates for the filter date-picker constraints',
	'/api/stat'                => 'JSON file details for the home-page tooltips',
	'/calc/list'               => 'JSON list of calculated fields for the Calc panel',
	'/dates/list'              => 'JSON list of date formats for the Date panel',
	'/geo/list'                => 'JSON list of saved coordinate column preferences for the Map panel',
	'/embed/:id'               => 'chrome-less embed view; requires a share token and is not a standalone page',
	'/groups/list'             => 'JSON list of value groups for the Group panel',
	'/extract/list'            => 'JSON list of the stored field extractions of a dataset',
	'/lookups/list'            => 'JSON list of the stored lookups of a dataset',
	'/share/:id'               => 'shared read-only canvas view; requires a signed token and cannot be navigated to directly',
	'/tutorial'                => 'this page',
);

sub intro     { return \@INTRO }
sub chapters  { return \@CHAPTERS }
sub faq       { return \@FAQ }
sub glossary  { return \@GLOSSARY }

sub parts {
	my @parts;

	for my $chapter (@CHAPTERS) {
		my $name = $chapter->{part};

		if (!@parts || $parts[-1]{name} ne $name) {
			push @parts, {
				name     => $name,
				id       => _slug($name),
				chapters => [],
			};
		}

		push @{ $parts[-1]{chapters} }, $chapter;
	}

	return \@parts;
}

sub covered_routes {
	my %routes;

	for my $chapter (@CHAPTERS) {
		for my $route (@{ $chapter->{routes} // [] }) {
			$routes{$route} = $chapter->{id};
		}
	}

	return \%routes;
}

sub exempt_routes {
	return { %EXEMPT_ROUTES };
}

sub chapter_for_action {
	my $action = $_[1];
	return unless defined $action;

	my $id = $ACTION_CHAPTERS{$action} or return;

	for my $chapter (@CHAPTERS) {
		return $chapter if $chapter->{id} eq $id;
	}

	return;
}

sub _slug {
	my ($text) = @_;

	my $slug = lc $text;
	$slug =~ s/[^a-z0-9]+/-/g;
	$slug =~ s/\A-+|-+\z//g;

	return $slug;
}

1;

=head1 NAME

Database::BI::Tutorial - the chapters of the in-application tutorial

=head1 SYNOPSIS

  use Database::BI::Tutorial;

  for my $part (@{ Database::BI::Tutorial->parts }) {
      print $part->{name}, ": ", scalar @{ $part->{chapters} }, " chapters\n";
  }

  my $chapter = Database::BI::Tutorial->chapter_for_action('bar_view');
  print $chapter->{title}, "\n" if $chapter;

=head1 DESCRIPTION

The tutorial that the application shows at C<GET /tutorial> is built from the
data in this module.  A chapter is one feature: a title, a short lead, numbered
steps, and the C<routes> that it covers.  The template renders the chapters in
order, so adding a feature means adding a hash here, not editing HTML.

A chapter may also have a C<walkthrough>: a worked example with a C<title>, an
C<intro>, a list of C<steps> that each say what to C<do> and what to C<see>,
and a C<result>.  The template shows it as one box, and the contents marks the
chapter so a reader can find it.

C<t/tutorial.t> checks that every GET page in L<Database::BI> is either covered
by a chapter or listed in C<exempt_routes()> with a reason.  Keep the sentences
short: the same test fails a lead, step, tip or walk-through sentence longer
than 25 words.

C<chapter_for_action()> maps a controller action to the chapter that helps with
that page.  The application calls it from a C<before_render> hook and the shared
layout shows the result as a C<Help: ...> link beside the main Tutorial link.
A new page action belongs in C<%ACTION_CHAPTERS>; the test fails until it is
there.

=head1 FUNCTIONS

Each is called as a class method or a plain function; none takes arguments
except C<chapter_for_action>.  The returned structures are the module's own
data: read them, do not change them.

=head2 intro

=head3 API SPECIFICATION

=head4 OUTPUT

	[ 'string', ... ]   # the introduction's sentences

=head2 chapters

=head3 API SPECIFICATION

=head4 OUTPUT

	[ {
	    id     => 'string',     # anchor, unique
	    part   => 'string',     # the part the chapter belongs to
	    title  => 'string',
	    lead   => 'string',
	    steps  => 'arrayref',   # sentences
	    tip    => 'string',     # optional
	    try    => 'hashref',    # optional; { href, label }
	    routes => 'arrayref',   # the GET routes the chapter covers
	    walkthrough => 'hashref', # optional; { title, intro, steps => [ { do, see } ], result }
	}, ... ]

In the order the page shows them.

=head2 faq

=head3 API SPECIFICATION

=head4 OUTPUT

	[ { question => 'string', answer => 'string', link => { text, href }? }, ... ]

C<link> makes the words C<text>, which occur once in C<answer>, a link to C<href>.

=head2 glossary

=head3 API SPECIFICATION

=head4 OUTPUT

	[ { term => 'string', meaning => 'string' }, ... ]

=head2 parts

=head3 API SPECIFICATION

=head4 OUTPUT

	[ { name => 'string', id => 'string', chapters => 'arrayref' }, ... ]

The chapters grouped by C<part>, in order.  C<id> is the part name in lower
case with each run of other characters replaced by C<->.  A new list is built
on each call.

=head2 covered_routes

=head3 API SPECIFICATION

=head4 OUTPUT

	{ '/route' => 'chapter-id', ... }

A route named by two chapters maps to the later one.

=head2 exempt_routes

=head3 API SPECIFICATION

=head4 OUTPUT

	{ '/route' => 'reason', ... }   # a copy: GET pages with no chapter, and why

=head2 chapter_for_action

=head3 API SPECIFICATION

=head4 INPUT

	$action   # a controller action name, e.g. 'bar_view'

=head4 OUTPUT

	A chapter hashref (as C<chapters> returns), or an empty list

An undefined or unknown action returns an empty list.  It must be called as a
class method: the action is the second argument.

=head1 AUTHOR

Nigel Horne C<< <njh@nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.

=cut
