# Guitar Learning

Play a real guitar along to a 3D note highway, on a monitor or through a Quest 2's passthrough.
The game listens through a microphone or audio interface and checks the notes and chords you play.

![The menu on a monitor](../docs/images/desktop-menu.png)

## Quick start

Desktop, with Godot 4.7:

    rust/build.sh release
    godot --xr-mode off --path guitar-learning

Quest 2, connected by USB in developer mode:

    guitar-learning/build_quest.sh
    guitar-learning/push_songs.sh

Then press **Calibrate timing** once before you play.

## More

- [Playing](../docs/playing.md)
- [How it works](../docs/how-it-works.md)
- [Development](../docs/development.md)
