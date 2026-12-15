import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../catalog/skill_catalog.dart';
import '../models/entities.dart';

class AppDatabase {
  AppDatabase._();
  static final AppDatabase instance = AppDatabase._();

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final docsDir = await getApplicationSupportDirectory();
    final dbPath = p.join(docsDir.path, 'nimo_ai.db');
    _db = await openDatabase(
      dbPath,
      version: 8,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
    return _db!;
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE projects (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        framework TEXT NOT NULL,
        package_id TEXT NOT NULL,
        github_repo TEXT,
        vercel_project_id TEXT,
        root_path TEXT NOT NULL,
        is_pinned INTEGER NOT NULL DEFAULT 0,
        memory_summary TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE messages (
        id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL,
        role TEXT NOT NULL,
        content TEXT NOT NULL,
        last_acked_seq INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL,
        written_files TEXT NOT NULL DEFAULT '',
        follow_up_chips TEXT NOT NULL DEFAULT '',
        response_time_ms INTEGER,
        first_token_ms INTEGER,
        token_count INTEGER,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE checkpoints (
        id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL,
        message_id TEXT NOT NULL,
        file_path TEXT NOT NULL,
        previous_content TEXT,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE models (
        id TEXT PRIMARY KEY,
        display_name TEXT,
        tier_label TEXT,
        hf_repo TEXT,
        filename TEXT,
        download_url TEXT,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        min_ram_gb INTEGER NOT NULL DEFAULT 4,
        recommended_ctx INTEGER NOT NULL DEFAULT 2048,
        sha256 TEXT,
        license TEXT,
        local_path TEXT,
        is_verified INTEGER NOT NULL DEFAULT 1,
        is_active INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE builds (
        id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL,
        project_name TEXT NOT NULL,
        format TEXT NOT NULL,
        path_used TEXT NOT NULL,
        status TEXT NOT NULL,
        output_path_or_url TEXT NOT NULL,
        log_summary TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE notifications_inbox (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        body TEXT NOT NULL,
        deep_link TEXT,
        received_at INTEGER NOT NULL,
        is_read INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE custom_ai_providers (
        id TEXT PRIMARY KEY,
        label TEXT NOT NULL,
        protocol TEXT NOT NULL,
        base_url TEXT NOT NULL,
        model_id TEXT NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 0,
        last_tested_ok INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute(
      'CREATE INDEX idx_messages_project_created ON messages (project_id, created_at)',
    );
    await db.execute(
      'CREATE INDEX idx_checkpoints_project_file_created ON checkpoints (project_id, file_path, created_at)',
    );

    await db.execute('''
      CREATE TABLE memories (
        id TEXT PRIMARY KEY,
        scope TEXT NOT NULL,
        project_id TEXT,
        fact TEXT NOT NULL,
        source TEXT NOT NULL DEFAULT 'auto',
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_memories_scope_project ON memories (scope, project_id, updated_at)',
    );

    await db.execute('''
      CREATE TABLE skills (
        id TEXT PRIMARY KEY,
        slug TEXT NOT NULL,
        title TEXT NOT NULL,
        description TEXT NOT NULL,
        trigger_keywords TEXT NOT NULL DEFAULT '',
        instructions TEXT NOT NULL,
        compact_instructions TEXT NOT NULL DEFAULT '',
        mode_scope TEXT NOT NULL DEFAULT 'builder',
        framework_filter TEXT NOT NULL DEFAULT 'all',
        activation TEXT NOT NULL DEFAULT 'auto',
        source TEXT NOT NULL DEFAULT 'custom',
        is_enabled INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_skills_enabled_activation ON skills (is_enabled, activation, updated_at)',
    );
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      const cols = [
        'ALTER TABLE models ADD COLUMN display_name TEXT',
        'ALTER TABLE models ADD COLUMN tier_label TEXT',
        'ALTER TABLE models ADD COLUMN hf_repo TEXT',
        'ALTER TABLE models ADD COLUMN filename TEXT',
        'ALTER TABLE models ADD COLUMN download_url TEXT',
        'ALTER TABLE models ADD COLUMN size_bytes INTEGER NOT NULL DEFAULT 0',
        'ALTER TABLE models ADD COLUMN min_ram_gb INTEGER NOT NULL DEFAULT 4',
        'ALTER TABLE models ADD COLUMN recommended_ctx INTEGER NOT NULL DEFAULT 2048',
        'ALTER TABLE models ADD COLUMN sha256 TEXT',
        'ALTER TABLE models ADD COLUMN license TEXT',
      ];
      for (final sql in cols) {
        try {
          await db.execute(sql);
        } catch (_) {}
      }
    }
    if (oldVersion < 3) {
      for (final sql in const [
        'ALTER TABLE messages ADD COLUMN response_time_ms INTEGER',
        'ALTER TABLE messages ADD COLUMN first_token_ms INTEGER',
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {}
      }
    }
    if (oldVersion < 4) {
      try {
        await db.execute(
          'ALTER TABLE projects ADD COLUMN is_pinned INTEGER NOT NULL DEFAULT 0',
        );
      } catch (_) {}
    }
    if (oldVersion < 5) {
      for (final sql in const [
        'CREATE INDEX IF NOT EXISTS idx_messages_project_created ON messages (project_id, created_at)',
        'CREATE INDEX IF NOT EXISTS idx_checkpoints_project_file_created ON checkpoints (project_id, file_path, created_at)',
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {}
      }
    }
    if (oldVersion < 6) {
      for (final sql in const [
        'ALTER TABLE messages ADD COLUMN token_count INTEGER',
        '''
        CREATE TABLE IF NOT EXISTS custom_ai_providers (
          id TEXT PRIMARY KEY,
          label TEXT NOT NULL,
          protocol TEXT NOT NULL,
          base_url TEXT NOT NULL,
          model_id TEXT NOT NULL,
          is_active INTEGER NOT NULL DEFAULT 0,
          last_tested_ok INTEGER NOT NULL DEFAULT 0,
          created_at INTEGER NOT NULL
        )
        ''',
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {}
      }
    }
    if (oldVersion < 7) {
      for (final sql in const [
        "ALTER TABLE projects ADD COLUMN memory_summary TEXT NOT NULL DEFAULT ''",
        '''
        CREATE TABLE IF NOT EXISTS memories (
          id TEXT PRIMARY KEY,
          scope TEXT NOT NULL,
          project_id TEXT,
          fact TEXT NOT NULL,
          source TEXT NOT NULL DEFAULT 'auto',
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )
        ''',
        'CREATE INDEX IF NOT EXISTS idx_memories_scope_project ON memories (scope, project_id, updated_at)',
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {}
      }
    }
    if (oldVersion < 8) {
      for (final sql in const [
        '''
        CREATE TABLE IF NOT EXISTS skills (
          id TEXT PRIMARY KEY,
          slug TEXT NOT NULL,
          title TEXT NOT NULL,
          description TEXT NOT NULL,
          trigger_keywords TEXT NOT NULL DEFAULT '',
          instructions TEXT NOT NULL,
          compact_instructions TEXT NOT NULL DEFAULT '',
          mode_scope TEXT NOT NULL DEFAULT 'builder',
          framework_filter TEXT NOT NULL DEFAULT 'all',
          activation TEXT NOT NULL DEFAULT 'auto',
          source TEXT NOT NULL DEFAULT 'custom',
          is_enabled INTEGER NOT NULL DEFAULT 1,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )
        ''',
        'CREATE INDEX IF NOT EXISTS idx_skills_enabled_activation ON skills (is_enabled, activation, updated_at)',
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {}
      }
    }
  }

  Future<List<Project>> listProjects() async {
    final db = await database;
    final rows = await db.query(
      'projects',
      orderBy: 'is_pinned DESC, updated_at DESC',
    );
    return rows.map(_mapProject).toList();
  }

  Future<void> upsertProject(Project project) async {
    final db = await database;
    await db.insert('projects', {
      'id': project.id,
      'name': project.name,
      'type': project.type.name,
      'framework': project.framework,
      'package_id': project.packageId,
      'github_repo': project.githubRepo,
      'vercel_project_id': project.vercelProjectId,
      'root_path': project.rootPath,
      'is_pinned': project.isPinned ? 1 : 0,
      'memory_summary': project.memorySummary,
      'created_at': project.createdAt.millisecondsSinceEpoch,
      'updated_at': project.updatedAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteProject(String projectId) async {
    final db = await database;
    await db.delete('messages', where: 'project_id = ?', whereArgs: [projectId]);
    await db.delete('checkpoints', where: 'project_id = ?', whereArgs: [projectId]);
    await db.delete('projects', where: 'id = ?', whereArgs: [projectId]);
  }

  Future<List<ChatMessage>> listMessages(String projectId) async {
    final db = await database;
    final rows = await db.query(
      'messages',
      where: 'project_id = ?',
      whereArgs: [projectId],
      orderBy: 'created_at ASC',
    );
    return rows.map(_mapMessage).toList();
  }

  Future<void> upsertMessage(ChatMessage msg) async {
    final db = await database;
    await db.insert('messages', {
      'id': msg.id,
      'project_id': msg.projectId,
      'role': msg.role,
      'content': msg.content,
      'last_acked_seq': msg.lastAckedSeq,
      'status': msg.status.name,
      'written_files': msg.writtenFiles.join('\n'),
      'follow_up_chips': msg.followUpChips.join('\n'),
      'response_time_ms': msg.responseTimeMs,
      'first_token_ms': msg.firstTokenMs,
      'token_count': msg.tokenCount,
      'created_at': msg.createdAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> addCheckpoint(FileCheckpoint cp) async {
    final db = await database;
    await db.insert('checkpoints', {
      'id': cp.id,
      'project_id': cp.projectId,
      'message_id': cp.messageId,
      'file_path': cp.filePath,
      'previous_content': cp.previousContent,
      'created_at': cp.createdAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);

    // Cap per-project checkpoints to last 40 records (~20 turns) in a single SQL statement
    await db.rawDelete(
      '''
      DELETE FROM checkpoints
      WHERE project_id = ?
        AND id NOT IN (
          SELECT id FROM checkpoints
          WHERE project_id = ?
          ORDER BY created_at DESC
          LIMIT 40
        )
      ''',
      [cp.projectId, cp.projectId],
    );
  }

  Future<FileCheckpoint?> popLatestCheckpointForFile({
    required String projectId,
    required String filePath,
  }) async {
    final db = await database;
    final rows = await db.query(
      'checkpoints',
      where: 'project_id = ? AND file_path = ?',
      whereArgs: [projectId, filePath],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    final cp = FileCheckpoint(
      id: r['id'] as String,
      projectId: r['project_id'] as String,
      messageId: r['message_id'] as String,
      filePath: r['file_path'] as String,
      previousContent: r['previous_content'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
    );
    await db.delete('checkpoints', where: 'id = ?', whereArgs: [cp.id]);
    return cp;
  }

  Future<List<FileCheckpoint>> popLatestTurnCheckpoints(
    String projectId,
  ) async {
    final db = await database;
    final latestRows = await db.query(
      'checkpoints',
      columns: ['message_id'],
      where: 'project_id = ?',
      whereArgs: [projectId],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    if (latestRows.isEmpty) return const [];
    final messageId = latestRows.first['message_id'] as String;
    final rows = await db.query(
      'checkpoints',
      where: 'project_id = ? AND message_id = ?',
      whereArgs: [projectId, messageId],
      orderBy: 'created_at DESC',
    );
    final out = rows
        .map(
          (r) => FileCheckpoint(
            id: r['id'] as String,
            projectId: r['project_id'] as String,
            messageId: r['message_id'] as String,
            filePath: r['file_path'] as String,
            previousContent: r['previous_content'] as String?,
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              r['created_at'] as int,
            ),
          ),
        )
        .toList();
    await db.delete(
      'checkpoints',
      where: 'project_id = ? AND message_id = ?',
      whereArgs: [projectId, messageId],
    );
    return out;
  }

  Future<List<LocalModelInfo>> listSavedCustomModels() async {
    final db = await database;
    final rows = await db.query('models');
    final out = <LocalModelInfo>[];
    for (final r in rows) {
      final url = r['download_url'] as String?;
      final name = r['display_name'] as String?;
      if (url == null || name == null) continue;
      out.add(
        LocalModelInfo(
          id: r['id'] as String,
          displayName: name,
          tierLabel: (r['tier_label'] as String?) ?? 'Pulled',
          hfRepo: (r['hf_repo'] as String?) ?? '',
          filename: (r['filename'] as String?) ?? '',
          downloadUrl: url,
          sizeBytes: (r['size_bytes'] as num?)?.toInt() ?? 0,
          minRamGb: (r['min_ram_gb'] as num?)?.toInt() ?? 4,
          recommendedCtx: (r['recommended_ctx'] as num?)?.toInt() ?? 2048,
          sha256: (r['sha256'] as String?) ?? '',
          license: (r['license'] as String?) ?? 'Unknown',
          localPath: r['local_path'] as String?,
          isVerified: (r['is_verified'] as int) == 1,
          isActive: (r['is_active'] as int) == 1,
        ),
      );
    }
    return out;
  }

  Future<Map<String, ({String? localPath, bool isVerified, bool isActive})>>
      loadModelStates() async {
    final db = await database;
    final rows = await db.query('models');
    return {
      for (final r in rows)
        r['id'] as String: (
          localPath: r['local_path'] as String?,
          isVerified: (r['is_verified'] as int) == 1,
          isActive: (r['is_active'] as int) == 1,
        ),
    };
  }

  Future<void> saveModelState({
    required String id,
    LocalModelInfo? metadata,
    String? localPath,
    required bool isVerified,
    required bool isActive,
  }) async {
    final db = await database;
    if (isActive) {
      await db.update('models', {'is_active': 0});
      await db.update('custom_ai_providers', {'is_active': 0});
    }
    if (metadata == null) {
      final updated = await db.update(
        'models',
        {
          'local_path': localPath,
          'is_verified': isVerified ? 1 : 0,
          'is_active': isActive ? 1 : 0,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (updated > 0) return;
    }
    await db.insert('models', {
      'id': id,
      'display_name': metadata?.displayName,
      'tier_label': metadata?.tierLabel,
      'hf_repo': metadata?.hfRepo,
      'filename': metadata?.filename,
      'download_url': metadata?.downloadUrl,
      'size_bytes': metadata?.sizeBytes ?? 0,
      'min_ram_gb': metadata?.minRamGb ?? 4,
      'recommended_ctx': metadata?.recommendedCtx ?? 2048,
      'sha256': metadata?.sha256,
      'license': metadata?.license,
      'local_path': localPath,
      'is_verified': isVerified ? 1 : 0,
      'is_active': isActive ? 1 : 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteModelRecord(String id) async {
    final db = await database;
    await db.delete('models', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<CustomAiProvider>> listCustomProviders() async {
    final db = await database;
    final rows = await db.query(
      'custom_ai_providers',
      orderBy: 'is_active DESC, created_at DESC',
    );
    return rows.map((r) {
      return CustomAiProvider(
        id: r['id'] as String,
        label: r['label'] as String,
        protocol: CustomAiProtocol.values.firstWhere(
          (e) => e.name == r['protocol'],
          orElse: () => CustomAiProtocol.openAiCompatible,
        ),
        baseUrl: r['base_url'] as String,
        modelId: r['model_id'] as String,
        isActive: (r['is_active'] as int? ?? 0) == 1,
        lastTestedOk: (r['last_tested_ok'] as int? ?? 0) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
      );
    }).toList();
  }

  Future<void> upsertCustomProvider(CustomAiProvider provider) async {
    final db = await database;
    if (provider.isActive) {
      await db.update('models', {'is_active': 0});
      await db.update('custom_ai_providers', {'is_active': 0});
    }
    await db.insert('custom_ai_providers', {
      'id': provider.id,
      'label': provider.label,
      'protocol': provider.protocol.name,
      'base_url': provider.baseUrl,
      'model_id': provider.modelId,
      'is_active': provider.isActive ? 1 : 0,
      'last_tested_ok': provider.lastTestedOk ? 1 : 0,
      'created_at': provider.createdAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> setActiveCustomProvider(String? providerId) async {
    final db = await database;
    await db.update('custom_ai_providers', {'is_active': 0});
    if (providerId != null) {
      await db.update('models', {'is_active': 0});
      await db.update(
        'custom_ai_providers',
        {'is_active': 1},
        where: 'id = ?',
        whereArgs: [providerId],
      );
    }
  }

  Future<void> deleteCustomProvider(String id) async {
    final db = await database;
    await db.delete('custom_ai_providers', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<MemoryFact>> listMemories({String? projectId}) async {
    final db = await database;
    final rows = projectId == null
        ? await db.query('memories', orderBy: 'updated_at DESC')
        : await db.query(
            'memories',
            where: "scope = 'global' OR project_id = ?",
            whereArgs: [projectId],
            orderBy: 'updated_at DESC',
          );
    return rows.map((r) {
      return MemoryFact(
        id: r['id'] as String,
        scope: (r['scope'] as String) == 'project'
            ? MemoryScope.project
            : MemoryScope.global,
        projectId: r['project_id'] as String?,
        fact: r['fact'] as String,
        source: (r['source'] as String?) ?? 'auto',
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
      );
    }).toList();
  }

  Future<void> upsertMemory(MemoryFact fact) async {
    final db = await database;
    await db.insert('memories', {
      'id': fact.id,
      'scope': fact.scope.name,
      'project_id': fact.projectId,
      'fact': fact.fact,
      'source': fact.source,
      'created_at': fact.createdAt.millisecondsSinceEpoch,
      'updated_at': fact.updatedAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);

    // Enforce bounded cap (max 50 global + 30 per-project) so memory stays tiny.
    final cap = fact.scope == MemoryScope.global ? 50 : 30;
    final overflow = await db.query(
      'memories',
      columns: ['id'],
      where: fact.scope == MemoryScope.global
          ? "scope = 'global'"
          : "scope = 'project' AND project_id = ?",
      whereArgs: fact.scope == MemoryScope.global ? null : [fact.projectId],
      orderBy: 'updated_at DESC',
      offset: cap,
    );
    for (final row in overflow) {
      await db.delete('memories', where: 'id = ?', whereArgs: [row['id']]);
    }
  }

  Future<void> deleteMemory(String id) async {
    final db = await database;
    await db.delete('memories', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearMemories({String? projectId}) async {
    final db = await database;
    if (projectId == null) {
      await db.delete('memories');
      await db.update('projects', {'memory_summary': ''});
    } else {
      await db.delete(
        'memories',
        where: 'project_id = ?',
        whereArgs: [projectId],
      );
      await db.update(
        'projects',
        {'memory_summary': ''},
        where: 'id = ?',
        whereArgs: [projectId],
      );
    }
  }

  Future<int> estimateMemoryStorageBytes() async {
    final db = await database;
    final memRows = await db.query('memories', columns: ['fact', 'source']);
    final projRows = await db.query('projects', columns: ['memory_summary']);
    var bytes = 0;
    for (final r in memRows) {
      bytes += ((r['fact'] as String?)?.length ?? 0) + 64;
    }
    for (final r in projRows) {
      bytes += ((r['memory_summary'] as String?)?.length ?? 0);
    }
    return bytes;
  }

  Future<void> seedBuiltinSkillsIfEmpty() async {
    final db = await database;
    final count = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM skills'),
    );
    if ((count ?? 0) > 0) return;
    for (final skill in SkillCatalog.builtinSkills()) {
      await upsertSkill(skill);
    }
  }

  Future<List<AiSkill>> listSkills() async {
    final db = await database;
    final rows = await db.query(
      'skills',
      orderBy: 'is_enabled DESC, source DESC, updated_at DESC',
    );
    return rows.map(_mapSkill).toList();
  }

  Future<void> upsertSkill(AiSkill skill) async {
    final db = await database;
    await db.insert('skills', {
      'id': skill.id,
      'slug': skill.slug,
      'title': skill.title,
      'description': skill.description,
      'trigger_keywords': skill.triggerKeywords,
      'instructions': skill.instructions,
      'compact_instructions': skill.compactInstructions,
      'mode_scope': skill.modeScope.name,
      'framework_filter': skill.frameworkFilter,
      'activation': skill.activation.name,
      'source': skill.source.name,
      'is_enabled': skill.isEnabled ? 1 : 0,
      'created_at': skill.createdAt.millisecondsSinceEpoch,
      'updated_at': skill.updatedAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteSkill(String id) async {
    final db = await database;
    await db.delete('skills', where: 'id = ?', whereArgs: [id]);
  }

  AiSkill _mapSkill(Map<String, Object?> r) {
    return AiSkill(
      id: r['id'] as String,
      slug: r['slug'] as String,
      title: r['title'] as String,
      description: r['description'] as String,
      triggerKeywords: (r['trigger_keywords'] as String?) ?? '',
      instructions: r['instructions'] as String,
      compactInstructions: (r['compact_instructions'] as String?) ?? '',
      modeScope: SkillModeScope.values.firstWhere(
        (e) => e.name == r['mode_scope'],
        orElse: () => SkillModeScope.builder,
      ),
      frameworkFilter: (r['framework_filter'] as String?) ?? 'all',
      activation: SkillActivation.values.firstWhere(
        (e) => e.name == r['activation'],
        orElse: () => SkillActivation.auto,
      ),
      source: SkillSource.values.firstWhere(
        (e) => e.name == r['source'],
        orElse: () => SkillSource.custom,
      ),
      isEnabled: (r['is_enabled'] as int? ?? 1) == 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
    );
  }

  Future<List<BuildRecord>> listBuilds() async {
    final db = await database;
    final rows = await db.query('builds', orderBy: 'created_at DESC');
    return rows.map((r) {
      return BuildRecord(
        id: r['id'] as String,
        projectId: r['project_id'] as String,
        projectName: r['project_name'] as String,
        format: BuildTargetFormat.values.firstWhere(
          (e) => e.name == r['format'],
          orElse: () => BuildTargetFormat.apk,
        ),
        pathUsed: r['path_used'] as String,
        status: r['status'] as String,
        outputPathOrUrl: r['output_path_or_url'] as String,
        logSummary: r['log_summary'] as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
      );
    }).toList();
  }

  Future<void> insertBuild(BuildRecord record) async {
    final db = await database;
    await db.insert('builds', {
      'id': record.id,
      'project_id': record.projectId,
      'project_name': record.projectName,
      'format': record.format.name,
      'path_used': record.pathUsed,
      'status': record.status,
      'output_path_or_url': record.outputPathOrUrl,
      'log_summary': record.logSummary,
      'created_at': record.createdAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<NotificationInboxItem>> listNotifications() async {
    final db = await database;
    final rows = await db.query(
      'notifications_inbox',
      orderBy: 'received_at DESC',
      limit: 10,
    );
    return rows.map((r) {
      return NotificationInboxItem(
        id: r['id'] as String,
        title: r['title'] as String,
        body: r['body'] as String,
        deepLink: r['deep_link'] as String?,
        receivedAt: DateTime.fromMillisecondsSinceEpoch(r['received_at'] as int),
        isRead: (r['is_read'] as int) == 1,
      );
    }).toList();
  }

  Future<void> insertNotification(NotificationInboxItem item) async {
    final db = await database;
    await db.insert('notifications_inbox', {
      'id': item.id,
      'title': item.title,
      'body': item.body,
      'deep_link': item.deepLink,
      'received_at': item.receivedAt.millisecondsSinceEpoch,
      'is_read': item.isRead ? 1 : 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);

    // Keep only last 10 FCM items
    final all = await db.query(
      'notifications_inbox',
      columns: ['id'],
      orderBy: 'received_at DESC',
    );
    if (all.length > 10) {
      for (final row in all.skip(10)) {
        await db.delete(
          'notifications_inbox',
          where: 'id = ?',
          whereArgs: [row['id']],
        );
      }
    }
  }

  Future<void> markAllNotificationsRead() async {
    final db = await database;
    await db.update('notifications_inbox', {'is_read': 1});
  }

  Project _mapProject(Map<String, Object?> r) {
    return Project(
      id: r['id'] as String,
      name: r['name'] as String,
      type: ProjectType.values.firstWhere(
        (e) => e.name == r['type'],
        orElse: () => ProjectType.web,
      ),
      framework: r['framework'] as String,
      packageId: r['package_id'] as String,
      githubRepo: r['github_repo'] as String?,
      vercelProjectId: r['vercel_project_id'] as String?,
      rootPath: r['root_path'] as String,
      isPinned: (r['is_pinned'] as int? ?? 0) == 1,
      memorySummary: (r['memory_summary'] as String?) ?? '',
      createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
    );
  }

  ChatMessage _mapMessage(Map<String, Object?> r) {
    final filesRaw = (r['written_files'] as String?) ?? '';
    final chipsRaw = (r['follow_up_chips'] as String?) ?? '';
    return ChatMessage(
      id: r['id'] as String,
      projectId: r['project_id'] as String,
      role: r['role'] as String,
      content: r['content'] as String,
      lastAckedSeq: r['last_acked_seq'] as int,
      status: MessageStatus.values.firstWhere(
        (e) => e.name == r['status'],
        orElse: () => MessageStatus.complete,
      ),
      writtenFiles: filesRaw.isEmpty ? const [] : filesRaw.split('\n'),
      followUpChips: chipsRaw.isEmpty ? const [] : chipsRaw.split('\n'),
      responseTimeMs: r['response_time_ms'] as int?,
      firstTokenMs: r['first_token_ms'] as int?,
      tokenCount: r['token_count'] as int?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
    );
  }
}
