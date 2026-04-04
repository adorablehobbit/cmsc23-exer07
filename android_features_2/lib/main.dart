import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:geolocator/geolocator.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';
import 'package:permission_handler/permission_handler.dart';

// ------------------------------------------
// MODEL FOR RECORDINGS
// ------------------------------------------

class RecordingEntry {
  final String filePath;
  final double latitude;
  final double longitude;
  final double motionIntensity;

  RecordingEntry({
    required this.filePath,
    required this.latitude,
    required this.longitude,
    required this.motionIntensity,
  });

  String get fileName => filePath.split('/').last;
  bool get isHighIntensity => motionIntensity >= 15.0;
}

// ------------------------------------------
// PROVIDER/PERSISTENCE
// ------------------------------------------

class RecordingsProvider extends ChangeNotifier {
  final List<RecordingEntry> _recordings = [];

  List<RecordingEntry> get recordings => List.unmodifiable(_recordings);

  void addRecording(RecordingEntry entry) {
    _recordings.insert(0, entry);
    notifyListeners();
  }
}

// ------------------------------------------
// MAIN APP
// ------------------------------------------

void main() {
  runApp(
    ChangeNotifierProvider(
      create: (_) => RecordingsProvider(),
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ambience Logger',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF3949AB)),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF3949AB),
          foregroundColor: Colors.white,
          elevation: 2,
        ),
      ),
      home: const HomePage(),
    );
  }
}

// ------------------------------------------
// HOME PAGE
// ------------------------------------------

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  // Permissions
  bool _audioPermissionGranted = false;
  bool _locationPermissionGranted = false;

  // Recording
  final AudioRecorder _recorder = AudioRecorder();
  bool _isRecording = false;

  // Playback
  final AudioPlayer _player = AudioPlayer();
  String? _playingFilePath;

  // Location
  Position? _currentPosition;
  StreamSubscription<Position>? _locationSubscription;

  // Motion
  final List<double> _motionSamples = [];
  StreamSubscription<AccelerometerEvent>? _accelSubscription;

  @override
  void initState() {
    super.initState();
    _startMotionStream();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initPermissions();
    });
  }

  @override
  void dispose() {
    _recorder.dispose();
    _player.dispose();
    _locationSubscription?.cancel();
    _accelSubscription?.cancel();
    super.dispose();
  }

  // -- PERMISSIONS ------------------------------------------  

  Future<void> _initPermissions() async {
    // Explicitly request both dialogs sequentially
    final statuses = await [
      Permission.microphone,
      Permission.locationWhenInUse,
    ].request();

    setState(() {
      _audioPermissionGranted =
          statuses[Permission.microphone]?.isGranted ?? false;
      _locationPermissionGranted =
          statuses[Permission.locationWhenInUse]?.isGranted ?? false;
    });

    if (_locationPermissionGranted) {
      // _currentPosition isn't null when user records
      try {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings:
              const LocationSettings(accuracy: LocationAccuracy.high),
        );
        setState(() => _currentPosition = pos);
      } catch (_) {}

      _startLocationStream();
    }
  }

  // -- LOCATION STREAM ------------------------------------------

  void _startLocationStream() {
    const locationSettings = LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 5,
    );

    _locationSubscription = Geolocator.getPositionStream(
      locationSettings: locationSettings,
    ).listen((Position pos) {
      setState(() => _currentPosition = pos);
    });
  }

  // -- MOTION STREAM ------------------------------------------

  void _startMotionStream() {
    _accelSubscription = accelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 250),
    ).listen((AccelerometerEvent event) {
      if (_isRecording) {
        final magnitude = sqrt(
          event.x * event.x + event.y * event.y + event.z * event.z,
        );
        _motionSamples.add(magnitude);
      }
    });
  }

  // -- RECORDING ------------------------------------------

  Future<void> _startRecording() async {
    if (!_audioPermissionGranted) {
      _showSnackBar('Microphone permission not granted.');
      return;
    }
    if (!_locationPermissionGranted || _currentPosition == null) {
      _showSnackBar('Location not available yet.');
      return;
    }
    if (_playingFilePath != null) {
      _showSnackBar('Stop the current playback before recording.');
      return;
    }

    final dir = await getApplicationDocumentsDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final filePath = '${dir.path}/recording_$timestamp.m4a';

    _motionSamples.clear();

    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc),
      path: filePath,
    );

    setState(() => _isRecording = true);
  }

  Future<void> _stopRecording() async {
    final path = await _recorder.stop();

    final avgMotion = _motionSamples.isEmpty
        ? 0.0
        : _motionSamples.reduce((a, b) => a + b) / _motionSamples.length;

    final entry = RecordingEntry(
      filePath: path ?? '',
      latitude: _currentPosition!.latitude,
      longitude: _currentPosition!.longitude,
      motionIntensity: avgMotion,
    );

    if (mounted) {
      context.read<RecordingsProvider>().addRecording(entry);
    }

    setState(() => _isRecording = false);
  }

  // -- PLAYBACK ------------------------------------------

  Future<void> _startPlayback(String filePath) async {
    if (_isRecording) {
      _showSnackBar('Cannot play while recording.');
      return;
    }
    if (_playingFilePath != null) {
      await _stopPlayback();
    }

    try {
      await _player.setFilePath(filePath);
      _player.play();
      setState(() => _playingFilePath = filePath);

      _player.playerStateStream.listen((state) {
        if (state.processingState == ProcessingState.completed) {
          if (mounted) setState(() => _playingFilePath = null);
        }
      });
    } catch (e) {
      _showSnackBar('Playback error: $e');
    }
  }

  Future<void> _stopPlayback() async {
    await _player.stop();
    setState(() => _playingFilePath = null);
  }

  // -- SNACKBAR/NOTIF ------------------------------------------

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  // -- BUILD APP ------------------------------------------

  @override
  Widget build(BuildContext context) {
    final recordings = context.watch<RecordingsProvider>().recordings;

    return Scaffold(
      appBar: AppBar(title: const Text('Ambience Logger')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  side: BorderSide(
                    color:
                        _isRecording ? Colors.red : const Color(0xFF3949AB),
                    width: 1.5,
                  ),
                  foregroundColor:
                      _isRecording ? Colors.red : const Color(0xFF3949AB),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 14,
                  ),
                ),
                onPressed: _isRecording ? _stopRecording : _startRecording,
                icon: Icon(
                  _isRecording ? Icons.stop : Icons.fiber_manual_record,
                  size: 18,
                ),
                label: Text(
                  _isRecording ? 'Stop Recording' : 'Start Recording',
                  style: const TextStyle(fontSize: 16),
                ),
              ),
            ),
          ),
          Expanded(
            child: recordings.isEmpty
                ? const Center(
                    child: Text(
                      'No recordings yet.',
                      style: TextStyle(color: Colors.grey),
                    ),
                  )
                : ListView.builder(
                    itemCount: recordings.length,
                    itemBuilder: (context, index) {
                      final rec = recordings[index];
                      final isPlaying = _playingFilePath == rec.filePath;
                      final isHighIntensity = rec.isHighIntensity;

                      return Container(
                        color: isHighIntensity
                            ? Colors.red.shade50
                            : Colors.transparent,
                        child: ListTile(
                          title: Text(
                            rec.fileName,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: isHighIntensity
                                  ? Colors.red.shade700
                                  : Colors.black87,
                            ),
                          ),
                          subtitle: Text(
                            '(${rec.latitude.toStringAsFixed(7)}, ${rec.longitude.toStringAsFixed(7)})\n'
                            'Motion intensity: ${rec.motionIntensity.toStringAsFixed(5)}',
                          ),
                          isThreeLine: true,
                          trailing: isPlaying
                              ? IconButton(
                                  icon: const Icon(Icons.stop,
                                      color: Colors.red, size: 20),
                                  onPressed: _stopPlayback,
                                )
                              : IconButton(
                                  icon: const Icon(Icons.play_arrow,
                                      color: Colors.black54, size: 20),
                                  onPressed: () =>
                                      _startPlayback(rec.filePath),
                                ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}