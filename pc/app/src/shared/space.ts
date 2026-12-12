// The 3D project as the core keeps it (Core/Space/SceneDocument.swift, JSON as JSONEncoder writes it):
// vectors are [x, y, z], times are seconds since 2001 (Swift's reference date).
export type Vec3 = [number, number, number];

export interface SceneObjectJSON {
  id: string;
  shape: string;
  name: string;
  color: string;
  position: Vec3;
  rotation: Vec3;
  scale: Vec3;
  /** Full size (metres) before scale and rotation. */
  size: Vec3;
  text?: string | null;
  /** A designed model's parts (positions relative to the model's origin, which stands on the floor). */
  parts?: SceneObjectJSON[] | null;
  createdAt?: number;
  material?: string | null;
  param?: number | null;
  design?: string | null;
}

export interface SceneDocumentJSON {
  name: string;
  objects: SceneObjectJSON[];
  selectedID?: string | null;
  updatedAt?: number;
}

/** A mesh from the core's MeshGenerator (the same geometry as the iPad's). */
export interface MeshBuffers {
  positions: Float32Array;
  normals: Float32Array;
  uvs: Float32Array;
  indices: Uint32Array;
}
