// The picture track of a video, written straight to disk as the page encodes it (mp4-muxer): each
// encoded piece with its time, the decoder's setup from the first one. FFmpeg then adds the sound.
import fs from 'node:fs';
import { Muxer, StreamTarget } from 'mp4-muxer';

export interface EncodedPiece {
  data: Uint8Array;
  key: boolean;
  timestamp: number;
  duration: number;
  decoderConfig?: { codec: string; description?: Uint8Array; codedWidth?: number; codedHeight?: number };
}

export class Mp4Writer {
  private fd: number | null;
  private muxer: Muxer<StreamTarget>;
  pieces = 0;
  bytes = 0;

  constructor(readonly file: string, readonly codec: 'avc' | 'vp9', width: number, height: number, fps: number) {
    fs.rmSync(file, { force: true });
    const fd = fs.openSync(file, 'w');
    this.fd = fd;
    this.muxer = new Muxer({
      target: new StreamTarget({ onData: (data, position) => { fs.writeSync(fd, data, 0, data.byteLength, position); } }),
      video: { codec, width, height, frameRate: fps },
      fastStart: false,
      firstTimestampBehavior: 'offset',
    });
  }

  add(piece: EncodedPiece) {
    const meta = piece.decoderConfig
      ? { decoderConfig: { codec: piece.decoderConfig.codec, description: piece.decoderConfig.description, codedWidth: piece.decoderConfig.codedWidth, codedHeight: piece.decoderConfig.codedHeight } }
      : undefined;
    this.muxer.addVideoChunkRaw(piece.data, piece.key ? 'key' : 'delta', piece.timestamp, piece.duration, meta as EncodedVideoChunkMetadata | undefined);
    this.pieces++;
    this.bytes += piece.data.byteLength;
  }

  finish() {
    this.muxer.finalize();
    this.closeFile();
  }

  cancel() {
    this.closeFile();
    fs.rmSync(this.file, { force: true });
  }

  private closeFile() {
    if (this.fd !== null) { fs.closeSync(this.fd); this.fd = null; }
  }
}
