import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/security/path_guard.dart';
import '../../core/services/native_bridge.dart';
import '../db/app_database.dart';
import '../models/entities.dart';

class StorageAudit {
  const StorageAudit({
    required this.sessionsBytes,
    required this.tempExportsBytes,
    required this.modelsBytes,
  });

  final int sessionsBytes;
  final int tempExportsBytes;
  final int modelsBytes;

  int get reclaimableBytes => sessionsBytes + tempExportsBytes;
}

class ProjectWorkspace {
  ProjectWorkspace._();
  static final ProjectWorkspace instance = ProjectWorkspace._();

  static const _uuid = Uuid();

  Future<Directory> _baseDir() async {
    return getApplicationSupportDirectory();
  }

  Future<String> projectRootFor(String projectId) async {
    final base = await _baseDir();
    final dir = Directory(p.join(base.path, 'projects', projectId));
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir.path;
  }

  Future<String> exportsDirPath() async {
    final base = await _baseDir();
    final dir = Directory(p.join(base.path, 'exports'));
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir.path;
  }

  Future<String> modelsDirPath() async {
    final base = await _baseDir();
    final dir = Directory(p.join(base.path, 'models'));
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir.path;
  }

  Future<void> deleteProjectRoot({
    required String projectId,
    required String projectRoot,
  }) async {
    final base = await _baseDir();
    final expectedRoot = p.normalize(p.join(base.path, 'projects', projectId));
    final normalizedRoot = p.normalize(projectRoot);
    if (normalizedRoot != expectedRoot) {
      throw ArgumentError(
        'Refusing to delete project outside its managed root.',
      );
    }
    final dir = Directory(normalizedRoot);
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  }

  Future<Map<String, String>> readProjectFiles(String projectRoot) async {
    final dir = Directory(projectRoot);
    if (!dir.existsSync()) return {};
    final result = <String, String>{};
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        final rel = p
            .relative(entity.path, from: projectRoot)
            .replaceAll('\\', '/');
        if (rel.startsWith('.git/') || rel.startsWith('build/')) continue;
        try {
          result[rel] = await entity.readAsString();
        } catch (_) {
          // Skip binary assets from text map
        }
      }
    }
    return result;
  }

  Future<void> writeSafeProjectFile({
    required String projectId,
    required String projectRoot,
    required String relativePath,
    required String content,
    String? checkpointMessageId,
  }) async {
    final file = PathGuard.resolveSafeFile(
      projectRoot: projectRoot,
      relativePath: relativePath,
    );
    String? previous;
    if (file.existsSync()) {
      previous = await file.readAsString();
    }
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    await file.writeAsString(content);

    if (checkpointMessageId != null) {
      await AppDatabase.instance.addCheckpoint(
        FileCheckpoint(
          id: _uuid.v4(),
          projectId: projectId,
          messageId: checkpointMessageId,
          filePath: relativePath,
          previousContent: previous,
          createdAt: DateTime.now(),
        ),
      );
    }
  }

  Future<void> deleteSafeProjectFile({
    required String projectId,
    required String projectRoot,
    required String relativePath,
    String? checkpointMessageId,
  }) async {
    final file = PathGuard.resolveSafeFile(
      projectRoot: projectRoot,
      relativePath: relativePath,
    );
    if (!file.existsSync()) return;
    final previous = await file.readAsString();
    if (checkpointMessageId != null) {
      await AppDatabase.instance.addCheckpoint(
        FileCheckpoint(
          id: _uuid.v4(),
          projectId: projectId,
          messageId: checkpointMessageId,
          filePath: relativePath,
          previousContent: previous,
          createdAt: DateTime.now(),
        ),
      );
    }
    await file.delete();
  }

  Future<bool> undoLatestFileEdit({
    required String projectId,
    required String projectRoot,
    required String relativePath,
  }) async {
    final cp = await AppDatabase.instance.popLatestCheckpointForFile(
      projectId: projectId,
      filePath: relativePath,
    );
    if (cp == null) return false;
    final file = PathGuard.resolveSafeFile(
      projectRoot: projectRoot,
      relativePath: relativePath,
    );
    if (cp.previousContent == null) {
      if (file.existsSync()) await file.delete();
    } else {
      if (!file.parent.existsSync()) file.parent.createSync(recursive: true);
      await file.writeAsString(cp.previousContent!);
    }
    return true;
  }

  Future<int> undoLatestTurnCheckpoints({
    required String projectId,
    required String projectRoot,
  }) async {
    final checkpoints = await AppDatabase.instance.popLatestTurnCheckpoints(
      projectId,
    );
    if (checkpoints.isEmpty) return 0;

    var restoredCount = 0;
    for (final cp in checkpoints) {
      final file = PathGuard.resolveSafeFile(
        projectRoot: projectRoot,
        relativePath: cp.filePath,
      );
      if (cp.previousContent == null) {
        if (file.existsSync()) {
          await file.delete();
        }
      } else {
        if (!file.parent.existsSync()) {
          file.parent.createSync(recursive: true);
        }
        await file.writeAsString(cp.previousContent!);
      }
      restoredCount++;
    }
    return restoredCount;
  }

  Future<Project> createProjectFromStarter(StarterAppTemplate starter) async {
    final id = _uuid.v4();
    final root = await projectRootFor(id);
    final html = await rootBundle.loadString(starter.assetHtmlPath);
    await writeSafeProjectFile(
      projectId: id,
      projectRoot: root,
      relativePath: 'index.html',
      content: html,
    );
    await writeSafeProjectFile(
      projectId: id,
      projectRoot: root,
      relativePath: 'README.md',
      content:
          '# ${starter.title}\n\n'
          '${starter.subtitle}\n\n'
          'Generated by Nimo AI (Static HTML, CSS & JS).\n\n'
          '## Project Structure\n\n'
          '- `index.html` — Complete offline-ready application\n'
          '- `README.md` — Setup and usage instructions\n\n'
          '## How to Run & Use\n\n'
          '1. Open the **Preview** tab in Nimo AI to run the app offline immediately.\n'
          '2. Open the **Code** tab to inspect or edit files.\n'
          '3. Or open `index.html` from `Documents/NimoAI/` in any browser.\n',
    );
    final now = DateTime.now();
    final project = Project(
      id: id,
      name: starter.title,
      type: ProjectType.web,
      framework: 'html',
      packageId: 'com.nimo.app.${starter.packageIdSuffix}',
      rootPath: root,
      createdAt: now,
      updatedAt: now,
    );
    await AppDatabase.instance.upsertProject(project);
    return project;
  }

  List<String> mvcSubdirectoriesFor(Project project) {
    return switch (project.type) {
      ProjectType.flutter => const [
        'lib/models',
        'lib/views',
        'lib/controllers',
        'lib/widgets',
        'test',
      ],
      ProjectType.androidNative => const [
        'app/src/main/java/com/nimo/app/model',
        'app/src/main/java/com/nimo/app/view',
        'app/src/main/java/com/nimo/app/controller',
        'app/src/main/res',
      ],
      ProjectType.web when project.framework == 'react' || project.framework == 'next' => const [
        'src/models',
        'src/views',
        'src/controllers',
        'src/components',
        'src/styles',
      ],
      ProjectType.web => const [
        'css',
        'js/models',
        'js/views',
        'js/controllers',
        'components',
      ],
      ProjectType.chatOnly => const [],
    };
  }

  /// Creates the project root + MVC directory skeleton locally and initializes
  /// `Documents/NimoAI/<NimoAI_Name>` upfront before code files arrive.
  Future<String> prepareProjectScaffoldDirectory(
    Project project, {
    List<Project> allProjects = const [],
  }) async {
    final folderName = documentsFolderNameFor(project, allProjects: allProjects);
    if (project.rootPath.isNotEmpty) {
      final rootDir = Directory(project.rootPath);
      if (!rootDir.existsSync()) {
        await rootDir.create(recursive: true);
      }
      for (final sub in mvcSubdirectoriesFor(project)) {
        final subDir = Directory(p.join(project.rootPath, sub));
        if (!subDir.existsSync()) {
          await subDir.create(recursive: true);
        }
      }
      // Ensure at least a stub README exists so Android MediaStore creates
      // Documents/NimoAI/NimoAI_<Name>/ upfront before generated code streams.
      final readmeFile = File(p.join(project.rootPath, 'README.md'));
      if (!readmeFile.existsSync()) {
        final stub =
            '# ${project.name}\n\nBuilding MVC structure in `Documents/NimoAI/$folderName`...\n';
        await readmeFile.writeAsString(stub);
        await syncProjectToDocuments(
          project: project,
          files: {'README.md': stub},
          allProjects: allProjects,
        );
      }
    }
    return folderName;
  }

  Future<String> exportProjectZip({
    required Project project,
    bool includeOfflineIcons = true,
    List<Project> allProjects = const [],
    Map<String, String>? filesOverride,
  }) async {
    final folderName = documentsFolderNameFor(project, allProjects: allProjects);
    final archive = Archive();
    final addedPaths = <String>{};

    if (filesOverride != null && filesOverride.isNotEmpty) {
      for (final entry in filesOverride.entries) {
        final rel = entry.key.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
        if (rel.isEmpty || rel.contains('..')) continue;
        final archivedPath = '$folderName/$rel';
        final bytes = Uint8List.fromList(utf8.encode(entry.value));
        archive.addFile(ArchiveFile(archivedPath, bytes.length, bytes));
        addedPaths.add(rel);
      }
    } else {
      final rootDir = Directory(project.rootPath);
      if (rootDir.existsSync()) {
        await for (final entity in rootDir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is File) {
            final rel = p
                .relative(entity.path, from: project.rootPath)
                .replaceAll('\\', '/');
            final bytes = await entity.readAsBytes();
            archive.addFile(ArchiveFile('$folderName/$rel', bytes.length, bytes));
            addedPaths.add(rel);
          }
        }
      }
    }

    if (includeOfflineIcons &&
        project.type == ProjectType.web &&
        !addedPaths.contains('vendor/lucide-icons.js')) {
      try {
        final vendorData = await rootBundle.load(
          'assets/vendor/lucide-icons.js',
        );
        final bytes = vendorData.buffer.asUint8List();
        archive.addFile(
          ArchiveFile('$folderName/vendor/lucide-icons.js', bytes.length, bytes),
        );
      } catch (_) {}
    }

    final zipBytes = ZipEncoder().encode(archive);
    final exportsPath = await exportsDirPath();
    final outPath = p.join(exportsPath, '$folderName.zip');
    await File(outPath).writeAsBytes(zipBytes);
    return outPath;
  }

  Future<({String zipPath, String fileName, bool savedToDownloads, String publicLocation})>
  downloadProjectZip({
    required Project project,
    List<Project> allProjects = const [],
    Map<String, String>? filesOverride,
  }) async {
    final folderName = documentsFolderNameFor(project, allProjects: allProjects);
    final fileName = '$folderName.zip';
    final zipPath = await exportProjectZip(
      project: project,
      allProjects: allProjects,
      filesOverride: filesOverride,
    );
    var saved = false;
    var location = zipPath;
    if (Platform.isAndroid) {
      final res = await NativeBridge.instance.saveFileToDownloads(
        sourcePath: zipPath,
        fileName: fileName,
      );
      saved = res.ok;
      if (res.ok) {
        location = res.location;
      }
    }
    return (
      zipPath: zipPath,
      fileName: fileName,
      savedToDownloads: saved,
      publicLocation: location,
    );
  }

  static String _baseFolderNameForTitle(String rawTitle) {
    final tokens = rawTitle
        .split(RegExp(r'[^A-Za-z0-9]+'))
        .where((w) => w.isNotEmpty)
        .toList();
    const skipWords = {'build', 'create', 'make', 'generate', 'a', 'an', 'the'};
    final filtered = tokens
        .where((w) => !skipWords.contains(w.toLowerCase()))
        .toList();
    final effective = filtered.isNotEmpty ? filtered : tokens;
    if (effective.length > 1 && effective.last.toLowerCase() == 'app') {
      effective.removeLast();
    }
    if (effective.isEmpty) return 'NimoAI_App';
    final pascal = effective
        .take(4)
        .map((w) => w.length == 1
            ? w.toUpperCase()
            : '${w[0].toUpperCase()}${w.substring(1)}')
        .join();
    final clipped = pascal.length > 28 ? pascal.substring(0, 28) : pascal;
    return 'NimoAI_$clipped';
  }

  String documentsFolderNameFor(
    Project project, {
    List<Project> allProjects = const [],
  }) {
    final base = _baseFolderNameForTitle(project.name);
    if (allProjects.isEmpty) return base;
    final sameNamed = allProjects
        .where(
          (p) =>
              p.type != ProjectType.chatOnly &&
              _baseFolderNameForTitle(p.name) == base,
        )
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (sameNamed.length <= 1) return base;
    final idx = sameNamed.indexWhere((p) => p.id == project.id);
    if (idx <= 0) return base;
    return '${base}_${idx + 1}';
  }

  Future<({bool ok, String path, int writtenCount})> syncProjectToDocuments({
    required Project project,
    required Map<String, String> files,
    List<Project> allProjects = const [],
  }) async {
    return NativeBridge.instance.syncProjectFilesToDocuments(
      projectFolder: documentsFolderNameFor(project, allProjects: allProjects),
      files: files,
    );
  }

  Future<StorageAudit> auditStorage() async {
    final base = await _baseDir();
    return StorageAudit(
      sessionsBytes: await _dirSize(Directory(p.join(base.path, 'sessions'))),
      tempExportsBytes: await _dirSize(
        Directory(p.join(base.path, 'tmp_build')),
      ),
      modelsBytes: await _dirSize(Directory(p.join(base.path, 'models'))),
    );
  }

  Future<int> cleanTemporaryCaches() async {
    final base = await _baseDir();
    var freed = 0;
    for (final folder in ['sessions', 'tmp_build']) {
      final dir = Directory(p.join(base.path, folder));
      if (dir.existsSync()) {
        freed += await _dirSize(dir);
        await dir.delete(recursive: true);
        dir.createSync(recursive: true);
      }
    }
    return freed;
  }

  Future<int> _dirSize(Directory dir) async {
    if (!dir.existsSync()) return 0;
    var total = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        total += await entity.length();
      }
    }
    return total;
  }
}
