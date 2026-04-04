import 'dart:async';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: ThemeData(primarySwatch: Colors.blue),
      home: const MyHomePage(title: 'Recorder Demo'),
    );
  }
}

class MyHomePage extends StatefulWidget {
  final String title;
  const MyHomePage({super.key, required this.title});

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  bool permissionGranted = false;
  final record = AudioRecorder();
  int recordCount = 0;
  bool isRecording = false;

  @override
  void initState() {
    _checkPermissions();
    super.initState();
  }

  @override
  void dispose() {
    record.dispose();
    super.dispose();
  }

  Future<void> _startRecording() async {
    if (permissionGranted) {
      var dir = await getApplicationDocumentsDirectory();
      var filePath = '${dir.path}/recording${++recordCount}';

      await record.start(RecordConfig(), path: filePath);

      setState(() {
        isRecording = true;
      });
    }
  }

  Future<void> _stopRecording() async {
    // stop stream
    await record.stop();

    setState(() {
      isRecording = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Center(
        child: OutlinedButton(
          onPressed: isRecording ? _stopRecording : _startRecording,
          child: Text(isRecording ? 'Stop ⏹' : 'Play ▶'),
        ),
      ),
    );
  }

  Future<void> _checkPermissions() async {
    // checks and requests for permission for audio record
    if (!await record.hasPermission()) return;

    permissionGranted = true;
  }
}
