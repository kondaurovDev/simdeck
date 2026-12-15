/** What a screenshot wrote; a point is what `tap` and `click` take. */
export type Shot = {
  path: string
  width: number
  height: number
  pointsPerPixel: number
  /** The same for two shots of one screen at any size; coarse — two plain screens may share it. */
  glance: string
}

/** A file of the caller's, or one simdeck makes in the temporary folder, its name starting with `name`. */
export type Shoot<Options> = {
  (file: string, options?: Options): Promise<Shot>
  (options?: Options & { name?: string }): Promise<Shot>
}

export const shooter =
  <Options extends object>(
    shoot: (file: string | undefined, options: Options & { name?: string }) => Promise<Shot>,
  ): Shoot<Options> =>
  (fileOrOptions?: string | (Options & { name?: string }), options?: Options) =>
    typeof fileOrOptions === "string"
      ? shoot(fileOrOptions, options ?? ({} as Options))
      : shoot(undefined, fileOrOptions ?? ({} as Options))
