use crate::{Effect, Event, Machine, Take};

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn array<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (head, tail) = self.0.split_first_chunk::<N>()?;
        self.0 = tail;
        Some(*head)
    }
    fn byte(&mut self) -> Option<u8> {
        self.array().map(|[value]| value)
    }
    fn number(&mut self) -> Option<f64> {
        self.array().map(f64::from_le_bytes)
    }
    fn count(&mut self) -> Option<usize> {
        usize::try_from(u32::from_le_bytes(self.array()?)).ok()
    }
    fn text(&mut self) -> Option<&'a str> {
        let length = self.count()?;
        let (head, tail) = self.0.split_at_checked(length)?;
        self.0 = tail;
        std::str::from_utf8(head).ok()
    }
    fn take(&mut self) -> Option<Take> {
        let path = self.text()?.into();
        Some(Take { path, seconds: self.number()? })
    }
}

fn event<'a>(input: &mut Reader<'a>) -> Option<Event<'a>> {
    Some(match input.byte()? {
        0 => Event::Start,
        1 => {
            let count = input.count()?;
            Event::Restore((0..count).map(|_| input.take()).collect::<Option<_>>()?)
        }
        2 => Event::Ready,
        3 => Event::Prepared,
        4 => Event::Elapsed(input.number()?),
        5 => Event::Ended(input.number()?),
        6 => {
            let id = i64::from_le_bytes(input.array()?);
            let take = match input.byte()? {
                0 => None,
                1 => Some(input.take()?),
                _ => return None,
            };
            Event::Joined(id, take)
        }
        7 => Event::Pause,
        8 => Event::Resume(input.text()?),
        9 => {
            let range = input.number()?..input.number()?;
            Event::Trim(range, input.text()?)
        }
        10 => Event::Stop,
        11 => Event::Cancel,
        12 => Event::DeviceLost,
        13 => Event::Failure,
        _ => return None,
    })
}

fn count(out: &mut Vec<u8>, count: usize) -> Option<()> {
    out.extend(u32::try_from(count).ok()?.to_le_bytes());
    Some(())
}

fn text(out: &mut Vec<u8>, value: &str) -> Option<()> {
    count(out, value.len())?;
    out.extend(value.as_bytes());
    Some(())
}

fn take(out: &mut Vec<u8>, value: &Take) -> Option<()> {
    text(out, &value.path)?;
    out.extend(value.seconds.to_le_bytes());
    Some(())
}

fn texts(out: &mut Vec<u8>, values: &[String]) -> Option<()> {
    count(out, values.len())?;
    values.iter().try_for_each(|value| text(out, value))
}

fn effect(out: &mut Vec<u8>, value: &Effect) -> Option<()> {
    match value {
        Effect::OpenCapture => out.push(0),
        Effect::CloseCapture => out.push(1),
        Effect::Begin(path) => {
            out.push(2);
            text(out, path)?
        }
        Effect::End => out.push(3),
        Effect::Join { id, paths, range, path } => {
            out.push(4);
            out.extend(id.to_le_bytes());
            texts(out, paths)?;
            out.push(u8::from(range.is_some()));
            if let Some(range) = range {
                out.extend(range.start.to_le_bytes());
                out.extend(range.end.to_le_bytes());
            }
            text(out, path)?
        }
        Effect::AbandonJoin => out.push(5),
        Effect::Publish(phase) => out.extend([6, *phase as u8]),
        Effect::NotStored { seconds, sent } => {
            out.extend([7, u8::from(seconds.is_some())]);
            if let Some(seconds) = seconds {
                out.extend(seconds.to_le_bytes());
            }
            out.push(u8::from(*sent))
        }
        Effect::Remove(paths) => {
            out.push(8);
            texts(out, paths)?
        }
    }
    Some(())
}

impl Machine {
    pub fn step(&mut self, input: &[u8]) -> Option<Vec<u8>> {
        let mut input = Reader(input);
        let event = event(&mut input)?;
        if !input.0.is_empty() {
            return None;
        }
        let effects = self.handle(event);
        let flags = u8::from(self.original_take())
            | u8::from(self.ending()) << 1
            | u8::from(self.trimming()) << 2
            | u8::from(self.result().is_some()) << 3;
        let mut out = vec![self.phase() as u8, flags];
        out.extend(self.completed().to_le_bytes());
        if let Some(result) = self.result() {
            take(&mut out, result)?;
        }
        texts(&mut out, self.files())?;
        count(&mut out, self.segments().len())?;
        self.segments().iter().try_for_each(|value| take(&mut out, value))?;
        count(&mut out, effects.len())?;
        effects.iter().try_for_each(|value| effect(&mut out, value))?;
        Some(out)
    }
}
