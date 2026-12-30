import abilityAccessCtrl from '@ohos.abilityAccessCtrl';
import bundleManager from '@ohos.bundle.bundleManager';
import deviceInfo from '@ohos.deviceInfo';
import common from '@ohos.app.ability.common';
import preferences from '@ohos.data.preferences';
import fs from '@ohos.file.fs';
import fileUri from '@ohos.file.fileuri';
import picker from '@ohos.file.picker';
import fileShare from '@ohos.fileshare';
import taskpool from '@ohos.taskpool';
import type { CloudResult } from 'libfile_kit_cloud.so';
import MethodCall from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodCall';
import Any from '@ohos/flutter_ohos/src/main/ets/plugin/common/Any';

interface Registration {
  key: string;
  uri: string;
  mode: number;
  owned: number;
}

@Concurrent
async function cloudOperation(operation: string, path: string, id: number, alias: string,
  active: boolean): Promise<CloudResult> {
  const cloud = await import('libfile_kit_cloud.so');
  return cloud.default.execute(operation, path, id, alias, active);
}

async function cloudAvailable(): Promise<boolean> {
  if (!canIUse('SystemCapability.FileManagement.CloudDiskManager')) { return false; }
  try {
    const cloud = await import('libfile_kit_cloud.so');
    return cloud.default.available();
  } catch (_) {
    // Older SDKs and devices may have the core picker but no native cloud module.
    return false;
  }
}

// The platform reads module.shareFiles. An explicit reference to the same
// profile on the UIAbility lets the plugin inspect the declaration.
async function addSharedDirectory(context: common.UIAbilityContext, caps: Map<string, Any>): Promise<void> {
  if (deviceInfo.sdkApiVersion < 26 || !['phone', 'tablet'].includes(deviceInfo.deviceType)) { return; }
  try {
    const ability = context.abilityInfo;
    const profiles = await bundleManager.getProfileByAbility(ability.moduleName, ability.name,
      'com.abandoft.file_kit.share_files');
    if (profiles.length === 1) {
      caps.set('ohosSharingProfile', profiles[0]);
      caps.set('ohosFilesDir', context.getApplicationContext().filesDir);
    }
  } catch (_) {
    // Hosts without the optional metadata still support the other picker APIs.
  }
}

export class DirectoryAccess {
  private readonly active = new Set<string>();

  handles(method: string): boolean {
    return ['getStorageCapabilities', 'pickPersistentDirectory', 'restoreDirectoryAccess',
      'releaseDirectoryAccess', 'revokeDirectoryAccess', 'openInFileManager',
      'requestDownloadDirectory', 'ohosCloudDisk'].includes(method);
  }

  private canPersist(context: common.UIAbilityContext): boolean {
    return canIUse('SystemCapability.FileManagement.AppFileService.FolderAuthorization') &&
      abilityAccessCtrl.createAtManager().checkAccessTokenSync(context.applicationInfo.accessTokenId,
        'ohos.permission.FILE_ACCESS_PERSIST') === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
  }

  async select(call: MethodCall, context: common.UIAbilityContext): Promise<string | null> {
    if (!canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection')) {
      throw new Error('Directory selection is unavailable on this device.');
    }
    const options = new picker.DocumentSelectOptions();
    const initial = call.argument('initialDirectory') as string | null;
    if (initial) { options.defaultFilePathUri = new fileUri.FileUri(initial).toString(); }
    options.selectMode = picker.DocumentSelectMode.FOLDER;
    options.maxSelectNumber = 1;
    const uris = await new picker.DocumentViewPicker(context).select(options);
    return uris.length > 0 ? uris[0] : null;
  }

  async localPath(uri: string, writable: boolean): Promise<string> {
    const path = new fileUri.FileUri(uri).path;
    if (!(await fs.stat(path)).isDirectory()) { throw new Error('Directory is not locally accessible.'); }
    // Check listing access without reading every asset name in the project.
    await fs.listFile(path, { listNum: 1 });
    if (writable && !(await fs.access(path, fs.AccessModeType.WRITE))) {
      throw new Error('The selected directory is not writable.');
    }
    return path;
  }

  private async openDirectory(context: common.UIAbilityContext, path: string): Promise<boolean> {
    if (!path.startsWith('file://docs/') && !path.startsWith('/storage/Users/')) { return false; }
    try {
      const uri = path.startsWith('file://') ? path : fileUri.getUriFromPath(path);
      if (!uri.startsWith('file://docs/')) { return false; }
      await context.openLink('filemanager://openDirectory', { parameters: { fileUri: uri } });
      return true;
    } catch (_) { return false; }
  }

  private policy(uri: string, mode: number): fileShare.PolicyInfo {
    return { uri: uri, operationMode: mode };
  }

  private async retained(uri: string, mode: number): Promise<boolean> {
    const checks = await fileShare.checkPersistentPermission([this.policy(uri, mode)]);
    return checks[0] === true;
  }

  private async save(store: preferences.Preferences, entries: Registration[]): Promise<void> {
    const previous = store.getSync('directories', []) as string[];
    const next = entries.map((item: Registration): string => JSON.stringify(item));
    if (next.length === 0) { store.deleteSync('directories'); }
    else { store.putSync('directories', next); }
    try {
      await store.flush();
    } catch (error) {
      // A failed flush leaves putSync's new value visible to subsequent reads.
      if (previous.length === 0) { store.deleteSync('directories'); }
      else { store.putSync('directories', previous); }
      throw error as Error;
    }
  }

  private async restore(item: Registration, entries: Registration[]): Promise<string> {
    if (!(await this.retained(item.uri, item.mode))) {
      this.active.delete(item.key);
      throw new Error('Directory permission was revoked.');
    }
    const alreadyActive = entries.some((entry: Registration): boolean =>
      entry.uri === item.uri && this.active.has(entry.key));
    const policy = this.policy(item.uri, item.mode);
    if (!alreadyActive) { await fileShare.activatePermission([policy]); }
    try {
      const path = await this.localPath(item.uri, (item.mode & fileShare.OperationMode.WRITE_MODE) !== 0);
      this.active.add(item.key);
      return path;
    } catch (error) {
      if (!alreadyActive) { await fileShare.deactivatePermission([policy]); }
      throw error as Error;
    }
  }

  private async release(item: Registration, others: Registration[], revoke: boolean): Promise<void> {
    const same = others.filter((entry: Registration): boolean => entry.uri === item.uri);
    if (this.active.has(item.key) && !same.some((entry: Registration): boolean => this.active.has(entry.key))) {
      if (await this.retained(item.uri, item.mode)) {
        await fileShare.deactivatePermission([this.policy(item.uri, item.mode)]);
      }
    }
    this.active.delete(item.key);
    if (revoke && item.owned !== 0 && same.length === 0 && await this.retained(item.uri, item.owned)) {
      await fileShare.revokePermission([this.policy(item.uri, item.owned)]);
    }
  }

  private async replace(store: preferences.Preferences, entries: Registration[],
    old: Registration | undefined, others: Registration[], item?: Registration): Promise<void> {
    // The previous grant must stay usable until the new registration is durable.
    await this.save(store, item ? others.concat([item]) : others);
    if (old && old.uri !== item?.uri) {
      try {
        await this.release(old, others, true);
      } catch (error) {
        await this.save(store, entries);
        throw error as Error;
      }
    }
  }

  async execute(call: MethodCall, context: common.UIAbilityContext): Promise<Any> {
    if (call.method === 'getStorageCapabilities') {
      const caps: Map<string, Any> = new Map();
      const selection = canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection');
      caps.set('pickDirectory', selection);
      caps.set('persistDirectory', selection && this.canPersist(context));
      caps.set('downloadDirectory', canIUse('SystemCapability.FileManagement.UserFileService'));
      await addSharedDirectory(context, caps);
      caps.set('cloudDisk', await cloudAvailable());
      caps.set('openInFileManager', canIUse('SystemCapability.FileManagement.UserFileService'));
      return caps;
    }
    if (call.method === 'ohosCloudDisk') {
      const answer: Map<string, Any> = new Map();
      if (!(await cloudAvailable())) {
        answer.set('code', 801);
        return answer;
      }
      const reply = await taskpool.execute(cloudOperation, call.argument('operation') as string,
        call.argument('path') as string, call.argument('displayNameResId') as number,
        call.argument('alias') as string, call.argument('active') as boolean) as CloudResult;
      answer.set('code', reply.code);
      const roots: Array<Map<string, Any>> = [];
      for (const item of reply.roots) {
        const root: Map<string, Any> = new Map();
        root.set('path', item.path);
        root.set('displayNameResId', item.displayNameResId);
        root.set('alias', item.alias);
        root.set('active', item.active);
        roots.push(root);
      }
      answer.set('roots', roots);
      return answer;
    }
    if (call.method === 'openInFileManager') {
      return await this.openDirectory(context, call.argument('path') as string);
    }
    if (call.method === 'requestDownloadDirectory') {
      const options = new picker.DocumentSaveOptions();
      options.pickerMode = picker.DocumentPickerMode.DOWNLOAD;
      const uris = await new picker.DocumentViewPicker(context).save(options);
      if (uris.length === 0) { return null; }
      if (call.argument('preferLocalPath') as boolean) {
        const path = new fileUri.FileUri(uris[0]).path;
        if (!(await fs.stat(path)).isDirectory() || !(await fs.access(path, fs.AccessModeType.WRITE))) {
          throw new Error('No writable local path for the selected download directory.');
        }
        return path;
      }
      return uris[0];
    }

    const key = call.argument('key') as string;
    const store = preferences.getPreferencesSync(context, { name: 'file_kit_directory_grants' });
    const entries = (store.getSync('directories', []) as string[]).map(
      (item: string): Registration => JSON.parse(item) as Registration);
    const old = entries.find((item: Registration): boolean => item.key === key);
    const others = entries.filter((item: Registration): boolean => item.key !== key);
    if (!old && call.method !== 'pickPersistentDirectory') { return null; }
    if (!this.canPersist(context)) {
      throw new Error('Directory persistence requires FILE_ACCESS_PERSIST and system folder authorization.');
    }
    if (old && call.method !== 'pickPersistentDirectory') {
      if (call.method === 'restoreDirectoryAccess') {
        return await this.restore(old, entries);
      }
      if (call.method === 'revokeDirectoryAccess') {
        await this.replace(store, entries, old, others);
      } else {
        await this.release(old, others, false);
      }
      return null;
    }

    const uri = await this.select(call, context);
    if (uri === null) { return null; }
    const writable = call.argument('writable') as boolean;
    const read = fileShare.OperationMode.READ_MODE;
    const write = fileShare.OperationMode.WRITE_MODE;
    const mode = writable ? read | write : read;
    const path = await this.localPath(uri, writable);
    const same = entries.find((item: Registration): boolean => item.uri === uri);
    if (same && same.mode !== mode) {
      throw new Error('Revoke the previous directory grant before changing its access mode.');
    }
    let owned = same?.owned ?? 0;
    let added = 0;
    if (!(await this.retained(uri, mode))) {
      if (!(await this.retained(uri, read))) { added |= read; }
      if (writable && !(await this.retained(uri, write))) { added |= write; }
      await fileShare.persistPermission([this.policy(uri, mode)]);
      owned |= added;
    }
    const item: Registration = { key: key, uri: uri, mode: mode, owned: owned };
    try {
      if (!(await this.retained(uri, mode))) { throw new Error('Could not retain directory permission.'); }
      await this.replace(store, entries, old, others, item);
    } catch (error) {
      if (added !== 0) { await fileShare.revokePermission([this.policy(uri, added)]); }
      throw error as Error;
    }
    this.active.add(key);
    return path;
  }
}
