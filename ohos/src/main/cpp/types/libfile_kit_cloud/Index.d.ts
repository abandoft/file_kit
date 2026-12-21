export interface SyncRoot {
  path: string;
  displayNameResId: number;
  alias: string;
  active: boolean;
}

export interface CloudResult {
  code: number;
  roots: SyncRoot[];
}

interface CloudDiskModule {
  available(): boolean;
  execute(operation: string, path: string, displayNameResId: number,
    alias: string, active: boolean): CloudResult;
}

declare const cloud: CloudDiskModule;
export default cloud;
