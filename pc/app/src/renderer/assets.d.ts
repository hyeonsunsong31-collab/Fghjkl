// Vite: an asset imported with ?url is its URL (the file is copied into the build).
declare module '*?url' {
  const url: string;
  export default url;
}
