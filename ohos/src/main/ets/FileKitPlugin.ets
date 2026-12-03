import common from '@ohos.app.ability.common';
import fs from '@ohos.file.fs';
import picker from '@ohos.file.picker';
import fileUri from '@ohos.file.fileuri';
import uniformType from '@ohos.data.uniformTypeDescriptor';
import { BusinessError } from '@ohos.base';
import AbilityAware from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/ability/AbilityAware';
import { AbilityPluginBinding } from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/ability/AbilityPluginBinding';
import { FlutterPlugin, FlutterPluginBinding } from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/FlutterPlugin';
import MethodCall from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodCall';
import MethodChannel, { MethodCallHandler, MethodResult } from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import Any from '@ohos/flutter_ohos/src/main/ets/plugin/common/Any';

class DocumentReader {
  readonly file: fs.File;
  private skip: number;
  private remaining: number | null;
  constructor(file: fs.File, start: number, end: number | null) {
    this.file = file;
    this.skip = start;
    this.remaining = end === null ? null : end - start;
  }

  async next(): Promise<Uint8Array | null> {
    // Cloud providers may return a pipe. Sequential reads also work without seeking.
    const chunkSize = 256 * 1024;
    if (this.skip > 0) {
      const discard = new ArrayBuffer(Math.min(chunkSize, this.skip));
      while (this.skip > 0) {
        const size = await fs.read(this.file.fd, discard, { length: Math.min(this.skip, discard.byteLength) });
        if (size === 0) { return null; }
        this.skip -= size;
      }
    }
    if (this.remaining === 0) { return null; }
    const buffer = new ArrayBuffer(Math.min(chunkSize, this.remaining ?? chunkSize));
    const size = await fs.read(this.file.fd, buffer);
    if (size === 0) { return null; }
    if (this.remaining !== null) { this.remaining -= size; }
    return new Uint8Array(size === buffer.byteLength ? buffer : buffer.slice(0, size));
  }
}

function mimeTypeForName(name: string): string | null {
  const dot = name.lastIndexOf('.');
  if (dot < 0) { return null; }
  try {
    const type = uniformType.getUniformDataTypeByFilenameExtension(name.substring(dot).toLowerCase());
    return uniformType.getTypeDescriptor(type)?.mimeTypes?.[0] ?? null;
  } catch (_) { return null; }
}

function acceptsFile(groups: Array<Map<string, Object>>, name: string, mime: string | null): boolean {
  if (groups.length === 0) { return true; }
  for (const group of groups) {
    const extensions = (group.get('extensions') as string[] | null) ?? [];
    const mimes = (group.get('mimeTypes') as string[] | null) ?? [];
    if (extensions.length === 0 && mimes.length === 0) { return true; }
    if (extensions.some((ext: string) => name.toLowerCase().endsWith('.' + ext.toLowerCase()))) { return true; }
    for (const type of mimes) {
      const filter = type.toLowerCase();
      if (filter === '*/*' || mime === filter ||
          (mime !== null && filter.endsWith('/*') && mime.startsWith(filter.slice(0, -1)))) { return true; }
    }
  }
  return false;
}

// DocumentViewPicker grants access to the selected URI. Broad storage permissions
// do not grant access to document providers and are deliberately not requested.
export default class FileKitPlugin implements FlutterPlugin, AbilityAware, MethodCallHandler {
  private context: common.UIAbilityContext | null = null;
  private channel: MethodChannel | null = null;
  private busy: boolean = false;
  private stage: string = 'picker';
  private owned: Set<string> = new Set();
  private releaseQueue: Promise<void> = Promise.resolve();
  private readers: Map<number, DocumentReader> = new Map();
  private nextReader: number = 0;

  getUniqueClassName(): string { return 'FileKitPlugin'; }
  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'com.abandoft.file_kit');
    this.channel.setMethodCallHandler(this);
  }
  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
    for (const reader of this.readers.values()) { try { fs.closeSync(reader.file); } catch (_) {} }
    this.readers.clear();
  }
  onAttachedToAbility(binding: AbilityPluginBinding): void { this.context = binding.getAbility().context; }
  onDetachedFromAbility(): void { this.context = null; }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    if (['openDocumentRead', 'readDocumentChunk', 'closeDocumentRead'].includes(call.method)) {
      this.readDocument(call, result);
      return;
    }
    if (call.method === 'releasePickedFiles') {
      const paths = call.argument('paths') as string[];
      this.releaseQueue = this.releaseQueue.then(() => this.releasePickedFiles(paths, result));
      return;
    }
    if (call.method === 'documentInfo' || call.method === 'listDirectory') {
      this.inspectDocument(call, result);
      return;
    }
    if (!['saveFile', 'openFiles', 'getDirectoryPaths', 'getSaveLocation', 'copyFile', 'materialize'].includes(call.method)) {
      result.notImplemented(); return;
    }
    if (this.busy) { result.error('BUSY', 'Another file operation is running.', null); return; }
    if (this.context === null) { result.error('NO_ABILITY', 'No foreground UIAbility.', null); return; }
    this.busy = true;
    this.execute(call, result, this.context);
  }

  private async readDocument(call: MethodCall, result: MethodResult): Promise<void> {
    try {
      if (call.method === 'openDocumentRead') {
        const start = call.argument('start') as number;
        const end = call.argument('end') as number | null;
        const file = await fs.open(call.argument('uri') as string, fs.OpenMode.READ_ONLY);
        if (this.channel === null) { await fs.close(file); return; }
        const handle = ++this.nextReader;
        this.readers.set(handle, new DocumentReader(file, start, end));
        result.success(handle);
        return;
      }
      const handle = call.argument('handle') as number;
      const reader = this.readers.get(handle);
      if (call.method === 'closeDocumentRead') {
        this.readers.delete(handle);
        if (reader !== undefined) { await fs.close(reader.file); }
        result.success(null);
      } else if (reader !== undefined) {
        result.success(await reader.next());
      } else { result.error('FILE_READ', 'Unknown file stream', null); }
    } catch (error) {
      const cause = error as BusinessError;
      result.error('FILE_READ', cause.message, cause.code);
    }
  }

  private async releasePickedFiles(paths: string[], result: MethodResult): Promise<void> {
    try {
      for (const path of paths) {
        if (!this.owned.has(path)) { continue; }
        try { await fs.unlink(path); } catch (error) {
          if ((error as BusinessError).code !== 13900002) { throw error as Error; }
        }
        try { await fs.rmdir(path.substring(0, path.lastIndexOf('/'))); } catch (error) {
          if ((error as BusinessError).code !== 13900002) { throw error as Error; }
        }
        this.owned.delete(path);
      }
      result.success(null);
    } catch (error) {
      const cause = error as BusinessError;
      result.error('FILE_CLEANUP', cause.message, cause.code);
    }
  }

  private async inspectDocument(call: MethodCall, result: MethodResult): Promise<void> {
    try {
      const uri = call.argument('uri') as string;
      const resource = new fileUri.FileUri(uri);
      if (call.method === 'documentInfo') {
        const handle = await fs.open(uri, fs.OpenMode.READ_ONLY);
        const info: Map<string, Any> = new Map();
        try {
          const stat = await fs.stat(handle.fd);
          info.set('name', resource.name);
          info.set('isDirectory', stat.isDirectory());
          info.set('canRead', true);
          if (stat.isFile()) { info.set('size', stat.size); }
          info.set('modifiedMillis', stat.mtime * 1000);
        } finally {
          await fs.close(handle);
        }
        result.success(info);
        return;
      }
      const entries: Array<Map<string, Any>> = [];
      const suffixStart = uri.search(/[?#]/);
      const prefix = suffixStart < 0 ? uri : uri.substring(0, suffixStart);
      const suffix = suffixStart < 0 ? '' : uri.substring(suffixStart);
      for (const name of await fs.listFile(resource.path)) {
        const path = resource.path + '/' + name;
        const stat = await fs.lstat(path);
        if (!stat.isFile() && !stat.isDirectory()) { continue; }
        const entry: Map<string, Any> = new Map();
        entry.set('name', name);
        if (stat.isFile()) { entry.set('mimeType', mimeTypeForName(name)); }
        // Keep the document provider's authority and any query parameters.
        entry.set('uri', prefix.replace(/\/$/, '') + '/' + encodeURIComponent(name) + suffix);
        entry.set('isDirectory', stat.isDirectory());
        entries.push(entry);
      }
      result.success(entries);
    } catch (error) {
      const cause = error as BusinessError;
      if (call.method === 'documentInfo' && (cause.code === 13900002 ||
          (call.argument('checkReadable') === true && cause.code === 13900013))) {
        result.success(null);
      } else {
        result.error('FILE_ACCESS', cause.message, cause.code);
      }
    }
  }

  private async execute(call: MethodCall, result: MethodResult, context: common.UIAbilityContext): Promise<void> {
    this.stage = 'picker';
    try {
      switch (call.method) {
        case 'saveFile': result.success(await this.save(call, context)); break;
        case 'openFiles': result.success(await this.open(call, context)); break;
        case 'getDirectoryPaths': {
          const directory = await this.directory(call, context);
          result.success(directory === null ? [] : [directory]); break;
        }
        case 'getSaveLocation': result.success(await this.saveLocation(call, context)); break;
        case 'copyFile':
          await this.copy(call.argument('sourcePath') as string, call.argument('destination') as string);
          result.success(null); break;
        case 'materialize': result.success(await this.materialize(call.argument('uri') as string, context)); break;
      }
    } catch (error) {
      const failure = error as BusinessError;
      const details: Map<string, Any> = new Map();
      details.set('stage', this.stage);
      details.set('nativeCode', failure.code ?? -1);
      result.error(`FILE_${this.stage.toUpperCase()}`, failure.message ?? 'File operation failed.', details);
    } finally {
      this.busy = false;
    }
  }

  private name(raw: string): string {
    if (raw.trim().length === 0 || raw === '.' || raw === '..' || /[\x00-\x1f/\\]/.test(raw)) {
      throw new Error('Invalid file name.');
    }
    return raw;
  }

  private async save(call: MethodCall, context: common.UIAbilityContext): Promise<string | null> {
    const source = call.argument('sourcePath') as string;
    this.stage = 'source';
    if (!(await fs.stat(source)).isFile()) { throw new Error('Source is not a regular file.'); }
    const target = await this.saveLocation(call, context);
    if (target === null) { return null; }
    await this.copy(source, target);
    return target;
  }

  private async saveLocation(call: MethodCall, context: common.UIAbilityContext): Promise<string | null> {
    const options = new picker.DocumentSaveOptions();
    const initial = call.argument('initialDirectory') as string | null;
    if (initial) { options.defaultFilePathUri = new fileUri.FileUri(initial).toString(); }
    options.newFileNames = [this.name((call.argument('fileName') as string | null) ?? 'untitled')];
    this.stage = 'picker';
    const targets = await new picker.DocumentViewPicker(context).save(options);
    return targets.length === 0 ? null : targets[0];
  }

  private async copy(source: string, destination: string): Promise<void> {
    let input: fs.File | null = null;
    let output: fs.File | null = null;
    try {
      this.stage = 'source_open';
      input = await fs.open(source, fs.OpenMode.READ_ONLY);
      const toDocument = destination.startsWith('file:') || destination.startsWith('content:');
      const expectedSize = toDocument ? (await fs.stat(input.fd)).size : null;
      this.stage = 'destination_open';
      const mode = fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC;
      output = await fs.open(destination, toDocument ? mode : mode | fs.OpenMode.CREATE);

      // A provider FD can be a stream. Read to EOF without seeking or relying on
      // its reported size. Only the sandbox side has regular-file semantics.
      this.stage = 'copy';
      const buffer = new ArrayBuffer(256 * 1024);
      let copied = 0;
      let count = await fs.read(input.fd, buffer);
      while (count > 0) {
        let written = 0;
        while (written < count) {
          const remaining = written === 0 ? buffer : buffer.slice(written, count);
          const size = await fs.write(output.fd, remaining, { length: count - written });
          if (size <= 0) { throw new Error('File write made no progress.'); }
          written += size;
        }
        copied += count;
        count = await fs.read(input.fd, buffer);
      }
      if (!toDocument) {
        this.stage = 'flush';
        await fs.fsync(output.fd);
      }
      this.stage = 'verify';
      const localSize = expectedSize ?? (await fs.stat(output.fd)).size;
      if (copied !== localSize) { throw new Error('Incomplete file copy.'); }
      this.stage = 'close';
      await fs.close(output); output = null;
      await fs.close(input); input = null;
    } finally {
      // Best-effort cleanup must never mask the actual permission/IO error.
      if (output !== null) { try { await fs.close(output); } catch (_) {} }
      if (input !== null) { try { await fs.close(input); } catch (_) {} }
    }
  }

  private async open(call: MethodCall, context: common.UIAbilityContext): Promise<Array<Map<string, string | null>>> {
    const options = new picker.DocumentSelectOptions();
    const initial = call.argument('initialDirectory') as string | null;
    if (initial) { options.defaultFilePathUri = new fileUri.FileUri(initial).toString(); }
    options.maxSelectNumber = call.argument('multiple') === true ? 500 : 1;
    options.selectMode = picker.DocumentSelectMode.FILE;
    const groups: Array<Map<string, Object>> = (call.argument('groups') as Array<Map<string, Object>>) ?? new Array<Map<string, Object>>();
    const filters: string[] = [];
    for (const group of groups) {
      const extensions = new Set<string>((group.get('extensions') as string[] | null) ?? []);
      let unrestricted = false;
      for (const mime of (group.get('mimeTypes') as string[] | null) ?? []) {
        if (mime.endsWith('/*')) { unrestricted = true; break; }
        try {
          const type = uniformType.getUniformDataTypeByMIMEType(mime);
          const suffixes = uniformType.getTypeDescriptor(type)?.filenameExtensions ?? [];
          if (suffixes.length === 0) { unrestricted = true; break; }
          for (const ext of suffixes) { extensions.add(ext); }
        } catch (_) { unrestricted = true; break; }
      }
      if (unrestricted || extensions.size === 0) { filters.length = 0; break; }
      filters.push(Array.from(extensions).map((ext: string) => '.' + ext.replace(/^\./, '')).join(','));
    }
    if (filters.length > 0) { options.fileSuffixFilters = filters; }
    const uris = await new picker.DocumentViewPicker(context).select(options);
    const paths: string[] = [];
    const files: Array<Map<string, string | null>> = [];
    try {
      for (const uri of uris) {
        const name = new fileUri.FileUri(uri).name;
        const mime = mimeTypeForName(name);
        if (!acceptsFile(groups, name, mime)) {
          throw new Error('The selected document does not match the requested file types.');
        }
        const info = new Map<string, string | null>();
        info.set('uri', uri); info.set('name', name); info.set('mimeType', mime);
        if (call.argument('preferStreaming') !== true) {
          const path = await this.materialize(uri, context);
          paths.push(path); info.set('path', path);
        }
        files.push(info);
      }
      return files;
    } catch (error) {
      for (const path of paths) {
        try { await fs.unlink(path); } catch (_) {}
        try { await fs.rmdir(path.substring(0, path.lastIndexOf('/'))); } catch (_) {}
        this.owned.delete(path);
      }
      throw error as Error;
    }
  }

  private async materialize(uri: string, context: common.UIAbilityContext): Promise<string> {
    const name = this.name(new fileUri.FileUri(uri).name);
    const directory = await fs.mkdtemp(`${context.cacheDir}/file_kit_pick_XXXXXX`);
    const destination = `${directory}/${name}`;
    try {
      await this.copy(uri, destination);
      this.owned.add(destination);
      return destination;
    } catch (error) {
      try { await fs.unlink(destination); } catch (_) {}
      try { await fs.rmdir(directory); } catch (_) {}
      throw error as Error;
    }
  }

  private async directory(call: MethodCall, context: common.UIAbilityContext): Promise<string | null> {
    const options = new picker.DocumentSelectOptions();
    const initial = call.argument('initialDirectory') as string | null;
    if (initial) { options.defaultFilePathUri = new fileUri.FileUri(initial).toString(); }
    options.selectMode = picker.DocumentSelectMode.FOLDER;
    options.maxSelectNumber = 1;
    const uris = await new picker.DocumentViewPicker(context).select(options);
    if (uris.length === 0) { return null; }
    this.stage = 'directory_access';
    const path = new fileUri.FileUri(uris[0]).path;
    // No fake conversion of a document URI to an accessible local path.
    if (!(await fs.stat(path)).isDirectory()) { throw new Error('Directory is not locally accessible. Import a ZIP into app storage instead.'); }
    await fs.listFile(path);
    return path;
  }
}
