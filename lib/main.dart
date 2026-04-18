




import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

void main() {
  runApp(const QuranSearchApp());
}

class QuranSearchApp extends StatelessWidget {
  const QuranSearchApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Quran Search',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1A6B3C),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      home: const QuranSearchScreen(),
    );
  }
}

// --- Models ---

class SearchResult {
  final String verseKey;
  final int verseId;
  final String arabicText;

  SearchResult({
    required this.verseKey,
    required this.verseId,
    required this.arabicText,
  });

  factory SearchResult.fromJson(Map<String, dynamic> json) {
    return SearchResult(
      verseKey: json['verse_key'] ?? '',
      verseId: json['verse_id'] ?? 0,
      arabicText: json['text'] ?? '',
    );
  }
}

class VerseDetail {
  final String verseKey;
  final String arabicText;
  final String translationText;
  final int pageNumber;
  final int juzNumber;

  VerseDetail({
    required this.verseKey,
    required this.arabicText,
    required this.translationText,
    required this.pageNumber,
    required this.juzNumber,
  });
}

class SearchPage {
  final List<SearchResult> results;
  final int totalResults;
  final int totalPages;
  final int currentPage;

  SearchPage({
    required this.results,
    required this.totalResults,
    required this.totalPages,
    required this.currentPage,
  });
}

// --- API Service ---

class QuranApiService {
  static const String _baseUrl = 'https://api.quran.com/api/v4';
  static const int _translationId = 203; // Al-Hilali & Khan
  static const int _pageSize = 10;

  Future<SearchPage> searchVerses(String query, {int page = 1}) async {
    // FIX: Wrapping query in quotes forces the API to search for the full phrase
    final exactQuery = '"$query"';
    
    final uri = Uri.parse(
      '$_baseUrl/search?q=${Uri.encodeComponent(exactQuery)}&size=$_pageSize&page=$page',
    );

    final response = await http.get(uri).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw Exception('Search failed: ${response.statusCode}');
    }

    final data = jsonDecode(response.body);
    final search = data['search'];
    final results = (search['results'] as List<dynamic>? ?? [])
        .map((r) => SearchResult.fromJson(r))
        .toList();

    return SearchPage(
      results: results,
      totalResults: search['total_results'] ?? 0,
      totalPages: search['total_pages'] ?? 1,
      currentPage: search['current_page'] ?? 1,
    );
  }

  Future<VerseDetail> fetchVerseDetail(SearchResult result) async {
    final uri = Uri.parse(
      '$_baseUrl/verses/by_key/${result.verseKey}?translations=$_translationId',
    );

    final response = await http.get(uri).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw Exception('Fetch verse failed: ${response.statusCode}');
    }

    final data = jsonDecode(response.body);
    final verse = data['verse'];
    final translations = verse['translations'] as List<dynamic>? ?? [];
    final translationText = translations.isNotEmpty
        ? (translations[0]['text'] ?? '').replaceAll(RegExp(r'<[^>]*>'), '')
        : 'No translation available';

    return VerseDetail(
      verseKey: result.verseKey,
      arabicText: result.arabicText,
      translationText: translationText,
      pageNumber: verse['page_number'] ?? 0,
      juzNumber: verse['juz_number'] ?? 0,
    );
  }

  Future<List<VerseDetail>> fetchAllDetails(List<SearchResult> results) async {
    final futures = results.map((r) => fetchVerseDetail(r)).toList();
    return await Future.wait(futures);
  }
}

// --- Search Screen ---

class QuranSearchScreen extends StatefulWidget {
  const QuranSearchScreen({super.key});

  @override
  State<QuranSearchScreen> createState() => _QuranSearchScreenState();
}

class _QuranSearchScreenState extends State<QuranSearchScreen> {
  final _searchController = TextEditingController();
  final _apiService = QuranApiService();
  final _scrollController = ScrollController();

  List<VerseDetail> _verses = [];
  bool _isLoadingInitial = false;
  bool _isFetchingAllInBackground = false;
  String? _error;
  String _lastQuery = '';
  Timer? _debounce;

  int _totalResults = 0;
  int _loadedCount = 0;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    final query = _searchController.text.trim();
    if (query == _lastQuery) return;
    
    _debounce?.cancel();
    // Only search if user has typed at least 3 characters to avoid noisy results
    if (query.length < 3 && query.isNotEmpty) return;

    _debounce = Timer(const Duration(milliseconds: 700), () {
      _startFreshSearch(query);
    });
  }

  Future<void> _startFreshSearch(String query) async {
    if (query.isEmpty) {
      setState(() {
        _verses = [];
        _error = null;
        _lastQuery = '';
        _totalResults = 0;
        _loadedCount = 0;
        _isFetchingAllInBackground = false;
      });
      return;
    }

    _lastQuery = query;
    setState(() {
      _isLoadingInitial = true;
      _isFetchingAllInBackground = false;
      _error = null;
      _verses = [];
      _totalResults = 0;
      _loadedCount = 0;
    });

    try {
      final page = await _apiService.searchVerses(query, page: 1);
      if (!mounted || _lastQuery != query) return;

      final details = await _apiService.fetchAllDetails(page.results);
      if (!mounted || _lastQuery != query) return;

      setState(() {
        _verses = details;
        _totalResults = page.totalResults;
        _loadedCount = details.length;
        _isLoadingInitial = false;
      });

      if (page.totalPages > 1) {
        _fetchAllRemainingPages(query, page.totalPages);
      }
    } catch (e) {
      if (mounted && _lastQuery == query) {
        setState(() {
          _error = "Make sure you are connected to the internet.";
          _isLoadingInitial = false;
        });
      }
    }
  }

  Future<void> _fetchAllRemainingPages(String query, int totalPages) async {
    setState(() => _isFetchingAllInBackground = true);

    for (int page = 2; page <= totalPages; page++) {
      if (!mounted || _lastQuery != query) return;

      try {
        final searchPage = await _apiService.searchVerses(query, page: page);
        if (!mounted || _lastQuery != query) return;

        final details = await _apiService.fetchAllDetails(searchPage.results);
        if (!mounted || _lastQuery != query) return;

        setState(() {
          _verses.addAll(details);
          _loadedCount = _verses.length;
        });
      } catch (e) {
        continue;
      }

      await Future.delayed(const Duration(milliseconds: 400));
    }

    if (mounted && _lastQuery == query) {
      setState(() => _isFetchingAllInBackground = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F5F0),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1A6B3C),
        foregroundColor: Colors.white,
        title: const Row(
          children: [
            Icon(Icons.menu_book_rounded, size: 22),
            SizedBox(width: 8),
            Text(
              'Quran Search',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 20),
            ),
          ],
        ),
        elevation: 2,
      ),
      body: Column(
        children: [
          Container(
            color: const Color(0xFF1A6B3C),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: TextField(
              controller: _searchController,
              style: const TextStyle(color: Colors.white, fontSize: 16),
              cursorColor: Colors.white,
              decoration: InputDecoration(
                hintText: 'Search exact phrase (e.g. "praise be to")',
                hintStyle: TextStyle(color: Colors.white.withOpacity(0.6)),
                prefixIcon: const Icon(Icons.search, color: Colors.white70),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, color: Colors.white70),
                        onPressed: () {
                          _searchController.clear();
                          _startFreshSearch('');
                        },
                      )
                    : null,
                filled: true,
                fillColor: Colors.white.withOpacity(0.15),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: Colors.white.withOpacity(0.3)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Colors.white, width: 1.5),
                ),
              ),
            ),
          ),

          if (_totalResults > 0 || _isLoadingInitial || _isFetchingAllInBackground)
            Container(
              width: double.infinity,
              color: const Color(0xFFE8F5E9),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  if (_isFetchingAllInBackground) ...[
                    const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF1A6B3C))),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      _isLoadingInitial
                          ? 'Searching...'
                          : _isFetchingAllInBackground
                              ? 'Found $_totalResults results — loading $_loadedCount...'
                              : 'Found $_totalResults results for "$_lastQuery"',
                      style: const TextStyle(color: Color(0xFF1A6B3C), fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),

          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoadingInitial) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFF1A6B3C)));
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.red),
            const SizedBox(height: 12),
            Text(_error!),
            TextButton(onPressed: () => _startFreshSearch(_lastQuery), child: const Text('Retry')),
          ],
        ),
      );
    }

    if (_lastQuery.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search, size: 64, color: Colors.grey.shade300),
            const SizedBox(height: 16),
            Text('Enter a phrase to search', style: TextStyle(color: Colors.grey.shade500, fontSize: 16)),
          ],
        ),
      );
    }

    if (_verses.isEmpty) {
      return Center(child: Text('No exact matches found for "$_lastQuery"'));
    }

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.all(12),
      itemCount: _verses.length + (_isFetchingAllInBackground ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == _verses.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          );
        }
        return VerseCard(verse: _verses[index], index: index);
      },
    );
  }
}

// --- Verse Card ---

class VerseCard extends StatelessWidget {
  final VerseDetail verse;
  final int index;

  const VerseCard({super.key, required this.verse, required this.index});

  String get _surahName {
    final surahId = verse.verseKey.split(':')[0];
    const names = {
      '1': 'Al-Fatihah', '2': 'Al-Baqarah', '3': 'Ali Imran', '4': 'An-Nisa', '5': 'Al-Maidah',
      '6': 'Al-Anam', '7': 'Al-Araf', '8': 'Al-Anfal', '9': 'At-Tawbah', '10': 'Yunus',
      '11': 'Hud', '12': 'Yusuf', '13': 'Ar-Rad', '14': 'Ibrahim', '15': 'Al-Hijr',
      '16': 'An-Nahl', '17': 'Al-Isra', '18': 'Al-Kahf', '19': 'Maryam', '20': 'Ta-Ha',
      '21': 'Al-Anbiya', '22': 'Al-Hajj', '23': 'Al-Muminun', '24': 'An-Nur', '25': 'Al-Furqan',
      '26': 'Ash-Shuara', '27': 'An-Naml', '28': 'Al-Qasas', '29': 'Al-Ankabut', '30': 'Ar-Rum',
      '31': 'Luqman', '32': 'As-Sajdah', '33': 'Al-Ahzab', '34': 'Saba', '35': 'Fatir',
      '36': 'Yasin', '37': 'As-Saffat', '38': 'Sad', '39': 'Az-Zumar', '40': 'Ghafir',
      '41': 'Fussilat', '42': 'Ash-Shura', '43': 'Az-Zukhruf', '44': 'Ad-Dukhan', '45': 'Al-Jathiyah',
      '46': 'Al-Ahqaf', '47': 'Muhammad', '48': 'Al-Fath', '49': 'Al-Hujurat', '50': 'Qaf',
      '51': 'Adh-Dhariyat', '52': 'At-Tur', '53': 'An-Najm', '54': 'Al-Qamar', '55': 'Ar-Rahman',
      '56': 'Al-Waqiah', '57': 'Al-Hadid', '58': 'Al-Mujadila', '59': 'Al-Hashr', '60': 'Al-Mumtahanah',
      '61': 'As-Saf', '62': 'Al-Jumuah', '63': 'Al-Munafiqun', '64': 'At-Taghabun', '65': 'At-Talaq',
      '66': 'At-Tahrim', '67': 'Al-Mulk', '68': 'Al-Qalam', '69': 'Al-Haqqah', '70': 'Al-Maarij',
      '71': 'Nuh', '72': 'Al-Jinn', '73': 'Al-Muzzammil', '74': 'Al-Muddaththir', '75': 'Al-Qiyamah',
      '76': 'Al-Insan', '77': 'Al-Mursalat', '78': 'An-Naba', '79': 'An-Naziat', '80': 'Abasa',
      '81': 'At-Takwir', '82': 'Al-Infitar', '83': 'Al-Mutaffifin', '84': 'Al-Inshiqaq', '85': 'Al-Buruj',
      '86': 'At-Tariq', '87': 'Al-Ala', '88': 'Al-Ghashiyah', '89': 'Al-Fajr', '90': 'Al-Balad',
      '91': 'Ash-Shams', '92': 'Al-Layl', '93': 'Ad-Duha', '94': 'Ash-Sharh', '95': 'At-Tin',
      '96': 'Al-Alaq', '97': 'Al-Qadr', '98': 'Al-Bayyinah', '99': 'Az-Zalzalah', '100': 'Al-Adiyat',
      '101': 'Al-Qariah', '102': 'At-Takathur', '103': 'Al-Asr', '104': 'Al-Humazah', '105': 'Al-Fil',
      '106': 'Quraysh', '107': 'Al-Maun', '108': 'Al-Kawthar', '109': 'Al-Kafirun', '110': 'An-Nasr',
      '111': 'Al-Masad', '112': 'Al-Ikhlas', '113': 'Al-Falaq', '114': 'An-Nas',
    };
    return names[surahId] ?? 'Surah $surahId';
  }

  @override
  Widget build(BuildContext context) {
    final parts = verse.verseKey.split(':');
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: const BoxDecoration(
              color: Color(0xFF1A6B3C),
              borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '$_surahName (${verse.verseKey})',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                ),
                Text('Juz ${verse.juzNumber}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  verse.arabicText,
                  textAlign: TextAlign.right,
                  textDirection: TextDirection.rtl,
                  style: const TextStyle(fontSize: 22, height: 1.8, color: Colors.black87),
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    verse.translationText,
                    style: const TextStyle(fontSize: 15, height: 1.5, color: Colors.black54),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}