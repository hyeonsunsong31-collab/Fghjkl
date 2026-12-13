// 3D text (SceneController.mesh(for:) for "text": MeshResource.generateText, the system font at 0.07 m,
// semibold, extruded 0.012 m, centred). The glyph outlines come from Pretendard SemiBold (Korean and
// Latin, as the iPad's system font with its Korean fallback), read with opentype.js and extruded.
import * as THREE from 'three';
import opentype from 'opentype.js';
import fontUrl from 'pretendard/dist/public/static/Pretendard-SemiBold.otf?url';
import { appAsset } from '../support/appAsset';

let font: Promise<opentype.Font | null> | null = null;

function loadFont(): Promise<opentype.Font | null> {
  font ??= fetch(appAsset(fontUrl)).then((r) => r.arrayBuffer()).then((b) => opentype.parse(b)).catch(() => null);
  return font;
}

/** The text as an extruded, centred geometry (null when the font cannot be read). */
export async function textGeometry(text: string, size = 0.07, depth = 0.012): Promise<THREE.BufferGeometry | null> {
  const f = await loadFont();
  if (!f) return null;
  const path = f.getPath(text || 'Kyora', 0, 0, size);
  const shapePath = new THREE.ShapePath();
  for (const cmd of path.commands) {
    // opentype draws with y down; three's y is up.
    switch (cmd.type) {
      case 'M': shapePath.moveTo(cmd.x, -cmd.y); break;
      case 'L': shapePath.lineTo(cmd.x, -cmd.y); break;
      case 'Q': shapePath.quadraticCurveTo(cmd.x1, -cmd.y1, cmd.x, -cmd.y); break;
      case 'C': shapePath.bezierCurveTo(cmd.x1, -cmd.y1, cmd.x2, -cmd.y2, cmd.x, -cmd.y); break;
      case 'Z': shapePath.currentPath?.closePath(); break;
    }
  }
  // three finds the holes by their winding (counter-clockwise outlines are solids).
  const shapes = shapePath.toShapes();
  if (!shapes.length) return null;
  const geometry = new THREE.ExtrudeGeometry(shapes, { depth, bevelEnabled: false, curveSegments: 6 });
  geometry.computeBoundingBox();
  const b = geometry.boundingBox!;
  geometry.translate(-(b.min.x + b.max.x) / 2, -(b.min.y + b.max.y) / 2, -depth / 2);
  geometry.computeVertexNormals();
  return geometry;
}
